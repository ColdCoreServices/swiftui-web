// ARC code inside a @catch handler, built with optimization as apps are: a weak load right after the weak store and a
// weak load right after a weak load (each of which the ARC optimizer turns into a plain retain), an unused autoreleased
// object (which it turns into a release), an @autoreleasepool and @synchronized. Each must run in the handler, not
// trap. Each phase prints its name first, so a trap names the phase that stopped.
#include <stdio.h>
#import <objc/NSObject.h>

@interface Thrown : NSObject
@property int code;
@end
@implementation Thrown
@end

static int checks = 0;
static int failures = 0;
static void check(int ok, const char *what) {
    checks++;
    if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static void fail(int code) {
    Thrown *thrown = [Thrown new];
    thrown.code = code;
    @throw thrown;
}

static int weakLoadInHandler(void) {
    int seen = 0;
    @try {
        fail(31);
    } @catch (Thrown *thrown) {
        __weak Thrown *weak = thrown;
        Thrown *strong = weak;
        seen = strong.code;
    }
    return seen;
}

static int poolAndLockInHandler(id lock) {
    int seen = 0;
    @try {
        fail(32);
    } @catch (Thrown *thrown) {
        @autoreleasepool {
            NSObject *temporary = [NSObject new];
            seen = temporary ? thrown.code : 0;
        }
        @synchronized(lock) { seen += 100; }
    }
    return seen;
}

static int droppedDeallocs = 0;

@interface Dropped : NSObject
@end
@implementation Dropped
- (void)dealloc { droppedDeallocs++; }
@end

static int droppedAutoreleaseInHandler(void) {
    int seen = 0;
    @try {
        fail(33);
    } @catch (Thrown *thrown) {
        __autoreleasing Dropped *dropped = [Dropped new];
        (void)dropped;
        seen = thrown.code;
    }
    return seen;
}

static int twoWeakLoadsInHandler(Thrown *object) {
    __weak Thrown *weak = object;
    int seen = 0;
    @try {
        fail(34);
    } @catch (Thrown *thrown) {
        Thrown *first = weak;
        Thrown *second = weak;
        seen = first.code + second.code;
    }
    return seen;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    printf("phase: a weak load right after the weak store, in a handler\n");
    check(weakLoadInHandler() == 31, "a weak load in a @catch handler reads the caught object");
    printf("phase: an autorelease pool and a lock, in a handler\n");
    check(poolAndLockInHandler([NSObject new]) == 132, "an @autoreleasepool and @synchronized run in a @catch handler");
    printf("phase: an unused autoreleased object, in a handler\n");
    check(droppedAutoreleaseInHandler() == 33 && droppedDeallocs == 1,
          "an unused autoreleased object in a @catch handler is released there");
    printf("phase: a weak load right after a weak load, in a handler\n");
    Thrown *object = [Thrown new];
    object.code = 17;
    check(twoWeakLoadsInHandler(object) == 34, "two weak loads in a @catch handler read the same object");
    printf("%d of %d checks passed\n", checks - failures, checks);
    return failures ? 1 : 0;
}
