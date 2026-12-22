#import <objc/NSObject.h>
#import "Guarded.h"

void GuardedThrow(void) {
    @throw [NSObject new];
}
