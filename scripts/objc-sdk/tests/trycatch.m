// Objective-C exceptions: @catch matches by class or superclass and tries its clauses in order, @catch (...) and
// @catch (id) catch anything, an exception no clause matches reaches an outer @try with each @finally run once on the
// way, a bare @throw rethrows, @finally keeps Darwin's semantics (its locals and loops work on the exception path, a
// throw from it replaces the exception in flight, a return from it discards that exception), @synchronized is left on
// a throw, a @try inside a @catch handler catches, rethrows and runs its @finally like any other, a thrown object
// outlives a pool popped while it unwinds, threads throw and rethrow their own exceptions at once, and every thrown
// object is released once its handler ends. Each phase prints its name first, so a trap or a hang names the phase
// that stopped.
#include <pthread.h>
#include <stdio.h>
#import <objc/NSObject.h>
#import <objc/objc-internal.h>

static int deallocs = 0;
static int thrownCount = 0;

@interface Thrown : NSObject
@property int code;
@end
@implementation Thrown
- (void)dealloc { __atomic_fetch_add(&deallocs, 1, __ATOMIC_SEQ_CST); [super dealloc]; }
@end

@interface Other : NSObject
@end
@implementation Other
@end

@interface Third : NSObject
@end
@implementation Third
@end

static int checks = 0;
static int failures = 0;
static void check(int ok, const char *what) {
    checks++;
    if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static void phase(const char *name) { printf("phase: %s\n", name); }

static void fail(int code) {
    Thrown *thrown = [Thrown new];
    thrown.code = code;
    __atomic_fetch_add(&thrownCount, 1, __ATOMIC_SEQ_CST);
    @throw [thrown autorelease];
}

static void caughtByClass(void) {
    int caught = 0, finallyRuns = 0;
    @try {
        fail(7);
    } @catch (Thrown *thrown) {
        caught = thrown.code;
    } @finally {
        finallyRuns++;
    }
    check(caught == 7 && finallyRuns == 1, "@catch (Thrown *) catches a Thrown and @finally runs once");
}

static void unmatchedReachesOuterTry(void) {
    int innerFinally = 0, outerCaught = 0, wrongCatch = 0;
    @try {
        @try {
            fail(8);
        } @catch (Other *other) {
            wrongCatch++;
        } @finally {
            innerFinally++;
        }
    } @catch (Thrown *thrown) {
        outerCaught = thrown.code;
    }
    check(!wrongCatch && innerFinally == 1 && outerCaught == 8, "an unmatched exception runs @finally and reaches the outer @try");
}

static void catchIdAndRethrow(void) {
    int inner = 0, outer = 0;
    @try {
        @try {
            fail(9);
        } @catch (id any) {
            inner = [any code];
            @throw;
        }
    } @catch (Thrown *thrown) {
        outer = thrown.code;
    }
    check(inner == 9 && outer == 9, "@catch (id) catches, and @throw; rethrows the same object");
}

static void clausesInOrder(void) {
    int wrong = 0, second = 0, outer = 0;
    @try {
        fail(12);
    } @catch (Other *other) {
        wrong++;
    } @catch (Thrown *thrown) {
        second = thrown.code;
    }
    @try {
        @try {
            fail(13);
        } @catch (Other *other) {
            wrong++;
        } @catch (Third *third) {
            wrong++;
        }
    } @catch (Thrown *thrown) {
        outer = thrown.code;
    }
    check(!wrong && second == 12 && outer == 13,
          "the second of two clauses catches, and an exception neither matches reaches the outer @try");
}

static void catchAllAndSuperclass(void) {
    int wrong = 0, afterTyped = 0, alone = 0, bySuper = 0;
    @try {
        fail(14);
    } @catch (Other *other) {
        wrong++;
    } @catch (...) {
        afterTyped++;
    }
    @try {
        fail(15);
    } @catch (...) {
        alone++;
    }
    @try {
        fail(16);
    } @catch (NSObject *object) {
        bySuper = [(Thrown *)object code];
    }
    check(!wrong && afterTyped == 1 && alone == 1 && bySuper == 16,
          "@catch (...) after a typed clause, a lone @catch (...), and @catch (NSObject *) catch a Thrown");
}

static void rethrowThroughFinally(void) {
    int finallyRuns = 0, outer = 0;
    @try {
        @try {
            fail(17);
        } @catch (Thrown *thrown) {
            @throw;
        } @finally {
            finallyRuns++;
        }
    } @catch (Thrown *thrown) {
        outer = thrown.code;
    }
    check(finallyRuns == 1 && outer == 17, "@throw; from a @catch runs that @try's @finally once and reaches the outer @try");
}

static int sumInFinally(int n) {
    int sum = -1;
    @try {
        @try {
            fail(18);
        } @finally {
            int base = n;
            int total = 0;
            for (int i = 0; i < 4; i++) total += i + base;
            sum = total;
        }
    } @catch (Thrown *thrown) {
    }
    return sum;
}

static int returnFromFinally(void) {
    @try {
        fail(19);
    } @finally {
        return 19;
    }
    return 0;
}

static void finallySemantics(void) {
    check(sumInFinally(3) == 18, "a local and a loop inside @finally work on the exception path");

    int outer = 0;
    @try {
        @try {
            fail(20);
        } @finally {
            fail(21);
        }
    } @catch (Thrown *thrown) {
        outer = thrown.code;
    }
    check(outer == 21, "an exception thrown from @finally replaces the one in flight");

    int before = deallocs;
    check(returnFromFinally() == 19, "return from @finally discards the exception in flight");
    check(deallocs - before == 0, "the discarded exception lives until its autorelease pool ends");
}

static NSObject *lock;
static void *takeLock(void *result) {
    @synchronized(lock) { *(int *)result = 1; }
    return NULL;
}

static void synchronizedLeftOnThrow(void) {
    lock = [NSObject new];
    @try {
        @synchronized(lock) { fail(10); }
    } @catch (Thrown *thrown) {
    }
    int tookLock = 0;
    pthread_t other;
    pthread_create(&other, NULL, takeLock, &tookLock);
    pthread_join(other, NULL);
    check(tookLock, "a throw out of @synchronized releases the lock for another thread");
}

/* Code after a nested @try's @finally, inside a handler, runs in the handler's catch pad; compiled without that pad,
 * WebAssembly's EH preparation turns its calls into traps. */
static void tryInsideHandler(void) {
    int innerCode = 0, innerFinally = 0, afterInner = 0;
    @try {
        fail(22);
    } @catch (Thrown *outer) {
        @try {
            fail(23);
        } @catch (Thrown *inner) {
            innerCode = inner.code;
        } @finally {
            innerFinally++;
        }
        afterInner = outer.code;
    }
    check(innerCode == 23 && innerFinally == 1 && afterInner == 22,
          "a @try inside a @catch handler catches, runs its @finally once, and the handler goes on");

    int outerFinally = 0, received = 0;
    @try {
        @try {
            fail(24);
        } @catch (Thrown *outer) {
            @try {
                fail(25);
            } @catch (Thrown *inner) {
                @throw;
            }
        } @finally {
            outerFinally++;
        }
    } @catch (Thrown *thrown) {
        received = thrown.code;
    }
    check(received == 25 && outerFinally == 1,
          "@throw; from a @catch inside a handler reaches the outer @try, and the handler's @finally runs once");

    int fromLock = 0, afterLock = 0;
    @try {
        fail(26);
    } @catch (Thrown *outer) {
        @try {
            @synchronized(lock) { fail(27); }
        } @catch (Thrown *inner) {
            fromLock = inner.code;
        }
        afterLock = outer.code;
    }
    int tookLock = 0;
    pthread_t other;
    pthread_create(&other, NULL, takeLock, &tookLock);
    pthread_join(other, NULL);
    check(fromLock == 27 && afterLock == 26 && tookLock,
          "a throw out of @synchronized inside a handler is caught there and releases the lock");
}

/* The pool that holds the thrown object's autorelease is popped by @finally while the exception unwinds: the
 * runtime's own reference keeps the object alive until its handler ends. */
static void poolPoppedWhileUnwinding(void) {
    int before = deallocs, code = 0, inHandler = -1;
    void *pool = objc_autoreleasePoolPush();
    @try {
        @try {
            fail(11);
        } @finally {
            objc_autoreleasePoolPop(pool);
        }
    } @catch (Thrown *thrown) {
        code = thrown.code;
        inHandler = deallocs - before;
    }
    check(code == 11 && inHandler == 0 && deallocs - before == 1,
          "a thrown object outlives a pool popped while it unwinds, and is released when its handler ends");
}

#define THREADS 4
#define THROWS 2000
static int threadCaught = 0, threadBad = 0;
static pthread_barrier_t threadStart;

static void *throwOwn(void *index) {
    pthread_barrier_wait(&threadStart);
    for (int i = 0; i < THROWS; i++) {
        @autoreleasepool {
            int code = (int)(long)index * THROWS + i;
            @try {
                @try {
                    fail(code);
                } @catch (Thrown *thrown) {
                    @throw;
                }
            } @catch (Thrown *thrown) {
                __atomic_fetch_add(&threadCaught, 1, __ATOMIC_SEQ_CST);
                if (thrown.code != code) __atomic_fetch_add(&threadBad, 1, __ATOMIC_SEQ_CST);
            }
        }
    }
    return NULL;
}

static void threadsThrowAtOnce(void) {
    pthread_t threads[THREADS];
    pthread_barrier_init(&threadStart, NULL, THREADS);
    for (long i = 0; i < THREADS; i++) pthread_create(&threads[i], NULL, throwOwn, (void *)i);
    for (int i = 0; i < THREADS; i++) pthread_join(threads[i], NULL);
    pthread_barrier_destroy(&threadStart);
    check(threadCaught == THREADS * THROWS && threadBad == 0,
          "four threads throw and rethrow at once, and each catches only its own exceptions");
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        phase("catch by class");
        caughtByClass();
        phase("unmatched");
        unmatchedReachesOuterTry();
        phase("catch id and rethrow");
        catchIdAndRethrow();
        phase("clauses in order");
        clausesInOrder();
        phase("catch-all and superclass");
        catchAllAndSuperclass();
        phase("rethrow through finally");
        rethrowThroughFinally();
        phase("finally semantics");
        finallySemantics();
        phase("synchronized");
        synchronizedLeftOnThrow();
        phase("try inside a catch handler");
        tryInsideHandler();
        phase("pool popped while unwinding");
        poolPoppedWhileUnwinding();
        phase("threads");
        threadsThrowAtOnce();
    }
    check(deallocs == thrownCount, "each thrown object is deallocated once after its handler ends");
    printf("%d of %d checks passed, %d of %d thrown objects deallocated\n", checks - failures, checks, deallocs,
           thrownCount);
    return failures ? 1 : 0;
}
