#include "CxxTwice.h"

int CxxTwice(int value) {
    if (value < 0) {
        throw value;
    }
    return value * 2;
}
