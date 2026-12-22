// Objective-C and C++ exceptions cross each other's handlers, as on Darwin: C++ catch (...) catches an Objective-C
// exception and runs the destructors it unwinds past, @catch (id) lets a C++ exception through to a C++ catch, and
// an Objective-C exception passes a C++ catch of another type.
#include <cstdio>
#include <stdexcept>
#include <string>
#import <objc/NSObject.h>

@interface Thrown : NSObject
@end
@implementation Thrown
@end

static int destroyed = 0;
struct Guard {
    ~Guard() { destroyed++; }
};

static void throwObjC() {
    Guard guard;
    @throw [[Thrown new] autorelease];
}

static int failures = 0;
static void check(bool ok, const char *what) {
    if (!ok) { std::printf("FAILED: %s\n", what); failures++; }
}

int main() {
    @autoreleasepool {
        bool caughtAll = false;
        try {
            throwObjC();
        } catch (...) {
            caughtAll = true;
        }
        check(caughtAll && destroyed == 1, "catch (...) catches an Objective-C exception after its destructors run");

        bool objcCaught = false, cxxCaught = false;
        try {
            @try {
                throw std::runtime_error("from C++");
            } @catch (id any) {
                objcCaught = true;
            }
        } catch (const std::runtime_error &error) {
            cxxCaught = std::string(error.what()) == "from C++";
        }
        check(!objcCaught && cxxCaught, "@catch (id) lets a C++ exception through to a C++ catch");

        bool wrongCxx = false, objcAfter = false;
        @try {
            try {
                throwObjC();
            } catch (const std::exception &error) {
                wrongCxx = true;
            }
        } @catch (Thrown *thrown) {
            objcAfter = true;
        }
        check(!wrongCxx && objcAfter, "an Objective-C exception passes catch (const std::exception &)");
    }
    std::printf("%d of 3 checks passed\n", 3 - failures);
    return failures ? 1 : 0;
}
