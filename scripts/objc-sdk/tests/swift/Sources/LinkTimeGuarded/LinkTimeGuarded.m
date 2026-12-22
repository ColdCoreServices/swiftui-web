#import <objc/NSObject.h>
#import "LinkTimeGuarded.h"

__attribute__((noinline)) static void LinkTimeThrow(void) {
    @throw [NSObject new];
}

int LinkTimeCatch(void) {
    @try {
        LinkTimeThrow();
    } @catch (id thrown) {
        return 1;
    }
    return 0;
}
