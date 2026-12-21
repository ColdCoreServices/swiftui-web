// The Objective-C runtime under real threads: +initialize runs once while other first senders wait for it, even for
// a method the initializing thread already sent, and a subclass initialized inside its superclass's +initialize
// waits for the superclass too; a weak store or load, an associated object read and an atomic getter wait for an
// object's +initialize without stopping other threads; method caches fill, grow and are freed while other threads
// read them, and answer while another thread holds the runtime lock; retains and releases from many threads balance;
// a weak load or an atomic getter never returns a deallocated object; each thread's autorelease pool keeps its
// objects until it ends; and a thread's objects autoreleased with no pool are released when it exits. Each phase
// prints its name first, so a hang names the phase that stalled.
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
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

/* Waits up to 5 s for `flag`. A deadlocked phase cannot be joined, so it ends the program with the phase named. */
static void await_or_exit(const int *flag, const char *what) {
    for (int ms = 0; !__atomic_load_n(flag, __ATOMIC_SEQ_CST); ms++) {
        if (ms == 5000) { printf("FAILED: %s (still waiting after 5 s)\n", what); _Exit(1); }
        usleep(1000);
    }
}

/* ---- +initialize of a subclass sent from its superclass's +initialize ---- */

static int baseDone = 0;
static int subSent = 0;
static int sawBaseUnfinished = 0;

@interface InitBase : NSObject
+ (int)ready;
@end
@interface InitSub : InitBase
@end

@implementation InitBase
+ (void)initialize {
    if (self != [InitBase class]) return;
    [InitSub ready];
    __atomic_store_n(&subSent, 1, __ATOMIC_SEQ_CST);
    usleep(100000);
    __atomic_store_n(&baseDone, 1, __ATOMIC_SEQ_CST);
}
+ (int)ready { return __atomic_load_n(&baseDone, __ATOMIC_SEQ_CST); }
@end
@implementation InitSub
@end

/* Thread 0's first send runs InitBase's +initialize, which sends InitSub ready and so runs InitSub's +initialize
 * inside it. Threads 1 to 3 send InitSub ready while InitBase's still sleeps. */
static void *subclass_first_send(void *index) {
    if (index) while (!__atomic_load_n(&subSent, __ATOMIC_SEQ_CST)) usleep(100);
    if (![InitSub ready]) __atomic_fetch_add(&sawBaseUnfinished, 1, __ATOMIC_SEQ_CST);
    return NULL;
}

/* ---- reads under a runtime lock of an object whose class is still in +initialize ---- */

enum { ESCAPE_WEAK_STORE, ESCAPE_WEAK_LOAD, ESCAPE_ASSOCIATED, ESCAPE_ATOMIC, ESCAPES };
static const char *const escapeClassNames[ESCAPES] = { "EscapeWeakStore", "EscapeWeakLoad", "EscapeAssociated", "EscapeAtomic" };
static const char *const escapeReads[ESCAPES] = { "a weak store", "a weak load", "an associated object read", "an atomic getter" };
static id escaped[ESCAPES], escapeRead[ESCAPES], escapeWeak[ESCAPES];
static int escapePublished[ESCAPES], escapeInitialized[ESCAPES], escapeReadDone[ESCAPES];
static int escapeKey;
static NSObject *escapeOwner;

@interface EscapeHolder : NSObject
@property (atomic, retain) id value;
@end
@implementation EscapeHolder
@synthesize value;
- (void)dealloc { [value release]; [super dealloc]; }
@end
static EscapeHolder *escapeHolder;

/* In the +initialize of `kind`'s class: an instance escapes to the reader thread, which reads it under one of the
 * runtime's locks while this thread sleeps, and then this thread needs that lock (a dealloc takes the weak and
 * associated-object locks; a setter of the same property takes its lock). The reader's send must wait for this
 * +initialize without holding the lock, as on Darwin, or both threads stop. */
static void escape_from_initialize(Class cls, int kind) {
    id obj = [[cls alloc] init];
    escaped[kind] = obj;
    if (kind == ESCAPE_WEAK_LOAD) objc_storeWeak(&escapeWeak[kind], obj);
    if (kind == ESCAPE_ASSOCIATED) objc_setAssociatedObject(escapeOwner, &escapeKey, obj, OBJC_ASSOCIATION_RETAIN);
    if (kind == ESCAPE_ATOMIC) escapeHolder.value = obj;
    __atomic_store_n(&escapePublished[kind], 1, __ATOMIC_SEQ_CST);
    usleep(100000);
    if (kind == ESCAPE_ATOMIC) escapeHolder.value = obj;
    else [[NSObject new] release];
}

/* Retain and release overrides give these classes custom retain and release, so the runtime sends them messages. */
#define ESCAPING_CLASS(Name, kind) \
    @interface Name : NSObject \
    @end \
    @implementation Name \
    + (void)initialize { if (self == [Name class]) escape_from_initialize(self, kind); } \
    - (id)retain { return [super retain]; } \
    - (oneway void)release { [super release]; } \
    @end
ESCAPING_CLASS(EscapeWeakStore, ESCAPE_WEAK_STORE)
ESCAPING_CLASS(EscapeWeakLoad, ESCAPE_WEAK_LOAD)
ESCAPING_CLASS(EscapeAssociated, ESCAPE_ASSOCIATED)
ESCAPING_CLASS(EscapeAtomic, ESCAPE_ATOMIC)

static void *initialize_escaping(void *kindp) {
    int kind = (int)(long)kindp;
    [objc_getClass(escapeClassNames[kind]) class];
    __atomic_store_n(&escapeInitialized[kind], 1, __ATOMIC_SEQ_CST);
    return NULL;
}

static void *read_escaped(void *kindp) {
    int kind = (int)(long)kindp;
    while (!__atomic_load_n(&escapePublished[kind], __ATOMIC_SEQ_CST)) usleep(100);
    id read = nil;
    switch (kind) {
    case ESCAPE_WEAK_STORE: read = objc_storeWeak(&escapeWeak[kind], escaped[kind]); break;
    case ESCAPE_WEAK_LOAD: read = [objc_loadWeakRetained(&escapeWeak[kind]) autorelease]; break;
    case ESCAPE_ASSOCIATED: read = objc_getAssociatedObject(escapeOwner, &escapeKey); break;
    case ESCAPE_ATOMIC: read = escapeHolder.value; break;
    }
    escapeRead[kind] = read;
    __atomic_store_n(&escapeReadDone[kind], 1, __ATOMIC_SEQ_CST);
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

/* ---- a cached lookup while another thread holds the runtime lock ---- */

/* libobjc's own lock, held from a test thread: a lookup that the method cache answers must not wait for it. */
extern char runtime_lock[];
extern void rlock_lock(void *lock);
extern void rlock_unlock(void *lock);

static Class wideClass;
static int lockHeld = 0, lockRelease = 0, cachedAnswered = 0;

static void *hold_runtime_lock(void *unused) {
    rlock_lock(runtime_lock);
    __atomic_store_n(&lockHeld, 1, __ATOMIC_SEQ_CST);
    while (!__atomic_load_n(&lockRelease, __ATOMIC_SEQ_CST)) usleep(1000);
    rlock_unlock(runtime_lock);
    return NULL;
}

static void *ask_cached(void *unused) {
    if (class_respondsToSelector(wideClass, @selector(m1))) __atomic_store_n(&cachedAnswered, 1, __ATOMIC_SEQ_CST);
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

    printf("phase: +initialize of a subclass sent from its superclass's +initialize\n");
    run_threads(subclass_first_send);
    check(sawBaseUnfinished == 0, "no other thread uses a subclass before its superclass's +initialize finishes");

    printf("phase: reads under a runtime lock of an object whose class is still in +initialize\n");
    escapeOwner = [NSObject new];
    escapeHolder = [EscapeHolder new];
    for (int kind = 0; kind < ESCAPES; kind++) {
        pthread_t initializer, reader;
        pthread_create(&initializer, NULL, initialize_escaping, (void *)(long)kind);
        pthread_create(&reader, NULL, read_escaped, (void *)(long)kind);
        char what[128];
        snprintf(what, sizeof what, "%s waits for +initialize and lets it finish", escapeReads[kind]);
        await_or_exit(&escapeInitialized[kind], what);
        await_or_exit(&escapeReadDone[kind], what);
        pthread_join(initializer, NULL);
        pthread_join(reader, NULL);
        check(escapeRead[kind] == escaped[kind], what);
    }
    objc_storeWeak(&escapeWeak[ESCAPE_WEAK_STORE], nil);
    objc_storeWeak(&escapeWeak[ESCAPE_WEAK_LOAD], nil);

    printf("phase: method caches\n");
    run_threads(send_many);
    int expected = 0;
    for (int n = 0; n < 32; n++) expected += n;
    int sumsMatch = 1;
    for (int i = 0; i < THREADS; i++)
        sumsMatch &= wideSums[i] == ROUNDS * expected && otherSums[i] == ROUNDS * (32 * 1000 + expected);
    check(sumsMatch, "every send reaches its own class's method while caches fill, grow, flush and are freed");

    printf("phase: a cached lookup while another thread holds the runtime lock\n");
    wideClass = [Wide class];
    check(class_respondsToSelector(wideClass, @selector(m1)), "Wide responds to m1");
    pthread_t lockHolder, asker;
    pthread_create(&lockHolder, NULL, hold_runtime_lock, NULL);
    while (!__atomic_load_n(&lockHeld, __ATOMIC_SEQ_CST)) usleep(100);
    pthread_create(&asker, NULL, ask_cached, NULL);
    for (int ms = 0; ms < 2000 && !__atomic_load_n(&cachedAnswered, __ATOMIC_SEQ_CST); ms++) usleep(1000);
    check(__atomic_load_n(&cachedAnswered, __ATOMIC_SEQ_CST),
          "class_respondsToSelector answers from the method cache while another thread holds the runtime lock");
    __atomic_store_n(&lockRelease, 1, __ATOMIC_SEQ_CST);
    pthread_join(lockHolder, NULL);
    pthread_join(asker, NULL);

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
