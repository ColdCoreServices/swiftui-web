// The Objective-C runtime under real threads: +initialize runs once while other first senders wait for it, even for
// a method the initializing thread already sent; method caches fill, grow and are freed while other threads read
// them; retains and releases from many threads balance; a weak load or an atomic getter never returns a deallocated
// object; each thread's autorelease pool keeps its objects until it ends; and a thread's objects autoreleased with no
// pool are released when it exits. Each phase prints its name first, so a hang names the phase that stalled.
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#import <objc/NSObject.h>
#import <objc/objc-internal.h>
#import <objc/runtime.h>

#define THREADS 4
#define LIVE 0x600d
#define DEAD 0xdead

static int checks = 0;
static int failures = 0;
static void check(int ok, const char *what) {
    checks++;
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
    [self ready];
    usleep(50000);
    __atomic_store_n(&initializeDone, 1, __ATOMIC_SEQ_CST);
}
+ (int)ready { return __atomic_load_n(&initializeDone, __ATOMIC_SEQ_CST); }
@end

/* Thread 0 runs +initialize, which sends ready itself; threads 1 to 3 send ready while it sleeps. */
static void *first_send(void *index) {
    usleep((long)index * 10000);
    if (![SlowInit ready]) __atomic_fetch_add(&sawUninitialized, 1, __ATOMIC_SEQ_CST);
    return NULL;
}

/* ---- method caches ---- */

#define METHODS(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15) \
    X(16) X(17) X(18) X(19) X(20) X(21) X(22) X(23) X(24) X(25) X(26) X(27) X(28) X(29) X(30) X(31)
#define DECLARE(n) - (int)m##n;
#define DEFINE(n) - (int)m##n { return n; }
#define DEFINE_OTHER(n) - (int)m##n { return 1000 + n; }
#define CALL(n) sum += [wide m##n]; otherSum += [other m##n];
#define ROUNDS 2000

@interface Wide : NSObject
METHODS(DECLARE)
@end
@implementation Wide
METHODS(DEFINE)
@end

/* The same selectors with other results: a send that reads a freed table, reused for the other class's cache, gets
 * the other class's method and breaks that class's sum. */
@interface OtherWide : NSObject
METHODS(DECLARE)
@end
@implementation OtherWide
METHODS(DEFINE_OTHER)
@end

/* Replacing a method with its own implementation changes nothing but flushes the class's caches. */
static void flush_caches(Class cls) {
    Method m = class_getInstanceMethod(cls, @selector(m0));
    class_replaceMethod(cls, @selector(m0), method_getImplementation(m), method_getTypeEncoding(m));
}

static int wideSums[THREADS], otherSums[THREADS];
static void *send_many(void *index) {
    Wide *wide = [Wide new];
    OtherWide *other = [OtherWide new];
    int sum = 0, otherSum = 0;
    for (int round = 0; round < ROUNDS; round++) {
        METHODS(CALL)
        if (round % 5 == (long)index) {
            flush_caches([Wide class]);
            flush_caches([OtherWide class]);
        }
    }
    wideSums[(long)index] = sum;
    otherSums[(long)index] = otherSum;
    [wide release];
    [other release];
    return NULL;
}

/* ---- retain and release ---- */

static NSObject *shared;
static void *retain_release(void *unused) {
    for (int i = 0; i < 100000; i++) { [shared retain]; [shared release]; }
    return NULL;
}

/* ---- weak loads and atomic properties ---- */

/* Deallocated objects are destructed but never freed, so no later object reuses their memory, and a load of a dead
 * object always reads DEAD instead of a newer object's LIVE. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-missing-super-calls"
@interface Item : NSObject {
@public
    int state;
}
@end
@implementation Item
- (instancetype)init { if ((self = [super init])) state = LIVE; return self; }
- (void)dealloc { state = DEAD; objc_destructInstance(self); }
@end
#pragma clang diagnostic pop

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

/* Odd rounds: the holder keeps the new Item and releases the one before it while getters read it. Even rounds: the
 * release is the last one, so the Item deallocates while weakSlot still points at it and readers load it. */
static void *replace_objects(void *unused) {
    for (int i = 0; i < 20000; i++) {
        @autoreleasepool {
            Item *strong = [Item new];
            objc_storeWeak(&weakSlot, strong);
            if (i & 1) holder.item = strong;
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

#define POOL_ROUNDS 1000
#define NO_POOL_OBJECTS 100
static int poolDeallocs = 0;
static int releasedEarly = 0;
static int keptLate = 0;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-missing-super-calls"
@interface Counted : NSObject {
@public
    int alive;
}
@end
@implementation Counted
- (instancetype)init { if ((self = [super init])) alive = 1; return self; }
- (void)dealloc {
    __atomic_store_n(&alive, 0, __ATOMIC_SEQ_CST);
    __atomic_fetch_add(&poolDeallocs, 1, __ATOMIC_SEQ_CST);
    objc_destructInstance(self);
}
@end
#pragma clang diagnostic pop

static void *own_pool(void *unused) {
    for (int i = 0; i < POOL_ROUNDS; i++) {
        Counted *counted;
        @autoreleasepool {
            counted = [[Counted new] autorelease];
            usleep(10);
            if (!__atomic_load_n(&counted->alive, __ATOMIC_SEQ_CST)) __atomic_fetch_add(&releasedEarly, 1, __ATOMIC_SEQ_CST);
        }
        if (__atomic_load_n(&counted->alive, __ATOMIC_SEQ_CST)) __atomic_fetch_add(&keptLate, 1, __ATOMIC_SEQ_CST);
    }
    return NULL;
}

static void *no_pool(void *unused) {
    for (int i = 0; i < NO_POOL_OBJECTS; i++) [[Counted new] autorelease];
    return NULL;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);

    printf("phase: +initialize\n");
    run_threads(first_send);
    check(initializeRuns == 1, "+initialize runs once");
    check(sawUninitialized == 0, "no other thread runs a class method before +initialize finishes");

    printf("phase: method caches\n");
    run_threads(send_many);
    int expected = 0;
    for (int n = 0; n < 32; n++) expected += n;
    int sumsMatch = 1;
    for (int i = 0; i < THREADS; i++)
        sumsMatch &= wideSums[i] == ROUNDS * expected && otherSums[i] == ROUNDS * (32 * 1000 + expected);
    check(sumsMatch, "every send reaches its own class's method while caches fill, grow, flush and are freed");

    printf("phase: retain and release\n");
    shared = [NSObject new];
    run_threads(retain_release);
    check([shared retainCount] == 1, "retains and releases from four threads balance");
    [shared release];

    printf("phase: weak loads and atomic getters\n");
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

    printf("phase: autorelease pools\n");
    run_threads(own_pool);
    check(releasedEarly == 0 && keptLate == 0 && poolDeallocs == THREADS * POOL_ROUNDS,
          "each thread's pool keeps its objects until it ends, and releases them then");
    int before = poolDeallocs;
    pthread_t lone;
    pthread_create(&lone, NULL, no_pool, NULL);
    pthread_join(lone, NULL);
    check(poolDeallocs - before == NO_POOL_OBJECTS, "a thread's objects autoreleased with no pool are released when it exits");

    printf("%d of %d checks passed (%d weak loads of live objects)\n", checks - failures, checks, liveSeen);
    return failures ? 1 : 0;
}
