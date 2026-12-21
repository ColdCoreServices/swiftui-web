// Objective-C exceptions: @catch matches by class, an exception no clause matches reaches an outer @try with each
// @finally run once on the way, @catch (id) and a bare @throw rethrow work, @synchronized is left on a throw, and
// a caught exception is released once its handler ends.
#include <pthread.h>
#include <stdio.h>
#import <objc/NSObject.h>

static int deallocs = 0;

@interface Thrown : NSObject
@property int code;
@end
@implementation Thrown
- (void)dealloc { deallocs++; [super dealloc]; }
@end

@interface Other : NSObject
@end
@implementation Other
@end

static int failures = 0;
static void check(int ok, const char *what) {
    if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static void fail(int code) {
    Thrown *thrown = [Thrown new];
    thrown.code = code;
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

int main(void) {
    @autoreleasepool {
        caughtByClass();
        unmatchedReachesOuterTry();
        catchIdAndRethrow();
        synchronizedLeftOnThrow();
    }
    check(deallocs == 4, "each thrown object is deallocated once after its handler ends");
    printf("%d of 5 checks passed, %d thrown objects deallocated\n", 5 - failures, deallocs);
    return failures ? 1 : 0;
}
