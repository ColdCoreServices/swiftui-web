// The Objective-C runtime under real threads: +initialize runs once while other first senders wait for it, method
// caches fill and grow while other threads read them, retains and releases from many threads balance, a weak load
// never returns a deallocated object, an atomic property getter never returns one either, and each thread's
// autorelease pool is its own.
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#import <objc/NSObject.h>
#import <objc/objc-internal.h>
#import <objc/runtime.h>

#define THREADS 4
#define LIVE 0x600d
#define DEAD 0xdead

static int failures = 0;
static void check(int ok, const char *what) {
    if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static void run_threads(void *(*body)(void *)) {
    pthread_t threads[THREADS];
    for (long i = 0; i < THREADS; i++) pthread_create(&threads[i], NULL, body, (void *)i);
    for (int i = 0; i < THREADS; i++) pthread_join(threads[i], NULL);
}

/* ---- +initialize ---- */

static int initializeRuns = 0;
static int initializeDone = 0;
static int sawUninitialized = 0;

@interface SlowInit : NSObject
+ (int)ready;
@end
@implementation SlowInit
+ (void)initialize {
    if (self != [SlowInit class]) return;
    __atomic_fetch_add(&initializeRuns, 1, __ATOMIC_SEQ_CST);
    usleep(50000);
    __atomic_store_n(&initializeDone, 1, __ATOMIC_SEQ_CST);
}
+ (int)ready { return __atomic_load_n(&initializeDone, __ATOMIC_SEQ_CST); }
@end

static void *first_send(void *unused) {
    if (![SlowInit ready]) __atomic_fetch_add(&sawUninitialized, 1, __ATOMIC_SEQ_CST);
    return NULL;
}

/* ---- method caches ---- */

#define METHODS(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15) \
    X(16) X(17) X(18) X(19) X(20) X(21) X(22) X(23) X(24) X(25) X(26) X(27) X(28) X(29) X(30) X(31)
#define DECLARE(n) - (int)m##n;
#define DEFINE(n) - (int)m##n { return n; }
#define CALL(n) sum += [target m##n];

@interface Wide : NSObject
METHODS(DECLARE)
@end
@implementation Wide
METHODS(DEFINE)
@end

/* Replacing a method with its own implementation changes nothing but flushes the class's caches. */
static void flush_caches(Class cls) {
    Method m = class_getInstanceMethod(cls, @selector(m0));
    class_replaceMethod(cls, @selector(m0), method_getImplementation(m), method_getTypeEncoding(m));
}

static int cacheSums[THREADS];
static void *send_many(void *index) {
    Wide *target = [Wide new];
    int sum = 0;
    for (int round = 0; round < 200; round++) {
        METHODS(CALL)
        if (round % 50 == (long)index) flush_caches(object_getClass(target));
    }
    cacheSums[(long)index] = sum;
    [target release];
    return NULL;
}

/* ---- retain and release ---- */

static NSObject *shared;
static void *retain_release(void *unused) {
    for (int i = 0; i < 100000; i++) { [shared retain]; [shared release]; }
    return NULL;
}

/* ---- weak loads and atomic properties ---- */

@interface Item : NSObject {
@public
    int state;
}
@end
@implementation Item
- (instancetype)init { if ((self = [super init])) state = LIVE; return self; }
- (void)dealloc { state = DEAD; [super dealloc]; }
@end

@interface Holder : NSObject
@property (atomic, retain) Item *item;
@end
@implementation Holder
@synthesize item;
- (void)dealloc { [item release]; [super dealloc]; }
@end

static id weakSlot;
static Holder *holder;
static int stop = 0;
static int deadSeen = 0;
static int liveSeen = 0;

static void *replace_objects(void *unused) {
    for (int i = 0; i < 20000; i++) {
        @autoreleasepool {
            Item *strong = [Item new];
            objc_storeWeak(&weakSlot, strong);
            holder.item = strong;
            [strong release];
        }
    }
    __atomic_store_n(&stop, 1, __ATOMIC_SEQ_CST);
    return NULL;
}

static void *load_objects(void *unused) {
    while (!__atomic_load_n(&stop, __ATOMIC_SEQ_CST)) {
        @autoreleasepool {
            Item *loaded = objc_loadWeakRetained(&weakSlot);
            if (loaded) {
                if (loaded->state != LIVE) __atomic_fetch_add(&deadSeen, 1, __ATOMIC_SEQ_CST);
                else __atomic_fetch_add(&liveSeen, 1, __ATOMIC_SEQ_CST);
                [loaded release];
            }
            Item *read = holder.item;
            if (read && read->state != LIVE) __atomic_fetch_add(&deadSeen, 1, __ATOMIC_SEQ_CST);
        }
    }
    return NULL;
}

/* ---- autorelease pools ---- */

static int poolDeallocs = 0;
@interface Counted : NSObject
@end
@implementation Counted
- (void)dealloc { __atomic_fetch_add(&poolDeallocs, 1, __ATOMIC_SEQ_CST); [super dealloc]; }
@end

static void *own_pool(void *unused) {
    for (int i = 0; i < 1000; i++) {
        @autoreleasepool {
            [[Counted new] autorelease];
            usleep(10);
        }
    }
    return NULL;
}

int main(void) {
    run_threads(first_send);
    check(initializeRuns == 1, "+initialize runs once");
    check(sawUninitialized == 0, "no first sender runs before +initialize finishes");

    run_threads(send_many);
    int expected = 0;
    for (int n = 0; n < 32; n++) expected += n;
    expected *= 200;
    int sumsMatch = 1;
    for (int i = 0; i < THREADS; i++) sumsMatch &= cacheSums[i] == expected;
    check(sumsMatch, "every send reaches its method while caches fill, grow and flush");

    shared = [NSObject new];
    run_threads(retain_release);
    check([shared retainCount] == 1, "retains and releases from four threads balance");
    [shared release];

    holder = [Holder new];
    pthread_t writer, readers[THREADS - 1];
    pthread_create(&writer, NULL, replace_objects, NULL);
    for (int i = 0; i < THREADS - 1; i++) pthread_create(&readers[i], NULL, load_objects, NULL);
    pthread_join(writer, NULL);
    for (int i = 0; i < THREADS - 1; i++) pthread_join(readers[i], NULL);
    objc_storeWeak(&weakSlot, nil);
    check(deadSeen == 0, "weak loads and atomic getters never return a deallocated object");
    check(liveSeen > 0, "weak loads raced the writer");
    [holder release];

    run_threads(own_pool);
    check(poolDeallocs == THREADS * 1000, "each thread's pool releases its own objects");

    printf("%d of 8 checks passed (%d weak loads of live objects)\n", 8 - failures, liveSeen);
    return failures ? 1 : 0;
}
