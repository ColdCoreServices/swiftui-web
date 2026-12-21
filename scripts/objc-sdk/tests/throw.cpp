// A C++ exception thrown two frames down is caught by type, and its message survives the unwind.
#include <cstdio>
#include <stdexcept>
#include <string>

static int depth(int level) {
    if (level == 0) throw std::runtime_error("thrown at depth 2");
    return depth(level - 1) + 1;
}

int main() {
    try {
        depth(2);
    } catch (const std::runtime_error &error) {
        std::printf("caught: %s\n", error.what());
        return std::string(error.what()) == "thrown at depth 2" ? 0 : 1;
    }
    std::printf("not caught\n");
    return 1;
}
