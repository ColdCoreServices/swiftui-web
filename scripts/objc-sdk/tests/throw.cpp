// A C++ exception thrown two frames down is caught by type, and its message survives the unwind. Then four threads
// throw, rethrow and catch their own exceptions at once, and each must catch only its own: a rethrow takes the
// exception from the thread's caught-exception stack, which is correct only when libc++abi keeps one per thread.
#include <atomic>
#include <cstdio>
#include <pthread.h>
#include <stdexcept>
#include <string>

static int depth(int level) {
    if (level == 0) throw std::runtime_error("thrown at depth 2");
    return depth(level - 1) + 1;
}

// A local changed in a catch (...) that rethrows, read after an outer catch: at -O1 its value reaches the outer
// handler through a PHI in a catchswitch block, where clang's instcombine had no place to insert and crashed.
struct Coded {
    int code;
};
static void throwCoded(int code) { throw Coded{code}; }
static int rethrowFailures = 0;
static void checkRethrow(int ok, const char *what) {
    if (!ok) { std::printf("FAILED: %s\n", what); rethrowFailures++; }
}
void localSurvivesRethrow() {
    int handled = 0, outer = 0;
    try {
        try {
            try {
                throwCoded(17);
            } catch (Coded &) {
                throw;
            }
        } catch (...) {
            handled++;
            throw;
        }
    } catch (Coded &coded) {
        outer = coded.code;
    }
    checkRethrow(handled == 1 && outer == 17, "a local changed in a rethrowing catch reaches the outer handler");
}

constexpr int THREADS = 4;
constexpr int THROWS = 10000;
static std::atomic<int> caught{0};
static std::atomic<int> wrong{0};
static pthread_barrier_t start;

static void *throwOwn(void *index) {
    int id = static_cast<int>(reinterpret_cast<long>(index));
    pthread_barrier_wait(&start);
    for (int i = 0; i < THROWS; i++) {
        int code = id * THROWS + i;
        try {
            try {
                throw std::runtime_error(std::to_string(code));
            } catch (const std::runtime_error &) {
                throw;
            }
        } catch (const std::runtime_error &error) {
            caught++;
            if (std::stoi(error.what()) != code) wrong++;
        }
    }
    return nullptr;
}

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    std::string message;
    try {
        depth(2);
    } catch (const std::runtime_error &error) {
        message = error.what();
    }

    pthread_t threads[THREADS];
    pthread_barrier_init(&start, nullptr, THREADS);
    for (long i = 0; i < THREADS; i++) pthread_create(&threads[i], nullptr, throwOwn, reinterpret_cast<void *>(i));
    for (pthread_t thread : threads) pthread_join(thread, nullptr);
    pthread_barrier_destroy(&start);

    localSurvivesRethrow();
    bool rethrown = rethrowFailures == 0;
    bool ok = message == "thrown at depth 2" && rethrown && caught == THREADS * THROWS && wrong == 0;
    std::printf("caught: %s; a local %s a rethrow; threads caught %d of %d, %d of them another thread's\n",
                message.c_str(), rethrown ? "survives" : "is wrong after", caught.load(), THREADS * THROWS, wrong.load());
    return ok ? 0 : 1;
}
