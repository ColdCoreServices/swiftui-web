// @synchronized under real threads. Two threads released together each add 2 to one counter 1000000 times, once
// inside a nested @synchronized on the same object and once after the inner block, so the total is exact only if the
// lock is recursive and the outer level still excludes after the inner one exits. A thread holding one object's lock
// does not block another thread taking another object's, and objc_sync_exit from a thread that does not hold the
// lock fails.
#include <pthread.h>
#include <stdio.h>
#include <unistd.h>
#import <objc/NSObject.h>
#import <objc/objc-internal.h>

static NSObject *token;
static long counter = 0;
static pthread_barrier_t start;

static int checks = 0;
static int failures = 0;
static void check(int ok, const char *what) {
    checks++;
    if (!ok) { printf("FAILED: %s\n", what); failures++; }
}

static void *work(void *unused) {
    (void)unused;
    pthread_barrier_wait(&start);
    for (int i = 0; i < 1000000; i++) {
        @synchronized(token) {
            @synchronized(token) {
                counter++;
            }
            counter++;
        }
    }
    return NULL;
}

/* ---- two objects ---- */

static NSObject *first, *second;
static int firstHeld = 0, secondTaken = 0, sawSecond = 0;

static void *holdFirst(void *unused) {
    (void)unused;
    @synchronized(first) {
        __atomic_store_n(&firstHeld, 1, __ATOMIC_SEQ_CST);
        for (int waited = 0; waited < 5000 && !__atomic_load_n(&secondTaken, __ATOMIC_SEQ_CST); waited++) usleep(1000);
        sawSecond = __atomic_load_n(&secondTaken, __ATOMIC_SEQ_CST);
    }
    return NULL;
}

static void *takeSecond(void *unused) {
    (void)unused;
    while (!__atomic_load_n(&firstHeld, __ATOMIC_SEQ_CST)) usleep(100);
    @synchronized(second) {
        __atomic_store_n(&secondTaken, 1, __ATOMIC_SEQ_CST);
    }
    return NULL;
}

/* ---- exit without holding ---- */

static int holding = 0, release = 0;
static void *holdToken(void *unused) {
    (void)unused;
    objc_sync_enter(token);
    __atomic_store_n(&holding, 1, __ATOMIC_SEQ_CST);
    while (!__atomic_load_n(&release, __ATOMIC_SEQ_CST)) usleep(100);
    objc_sync_exit(token);
    return NULL;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    token = [NSObject new];

    printf("phase: nested\n");
    pthread_t a, b;
    pthread_barrier_init(&start, NULL, 2);
    if (pthread_create(&a, NULL, work, NULL) || pthread_create(&b, NULL, work, NULL)) {
        printf("pthread_create failed\n");
        return 1;
    }
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    pthread_barrier_destroy(&start);
    check(counter == 4000000, "nested @synchronized on one object is recursive and excludes the other thread");

    printf("phase: two objects\n");
    first = [NSObject new];
    second = [NSObject new];
    pthread_create(&a, NULL, holdFirst, NULL);
    pthread_create(&b, NULL, takeSecond, NULL);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    check(sawSecond, "a thread holding one object's lock does not block another object's");

    printf("phase: exit without holding\n");
    pthread_create(&a, NULL, holdToken, NULL);
    while (!__atomic_load_n(&holding, __ATOMIC_SEQ_CST)) usleep(100);
    int notOwner = objc_sync_exit(token);
    __atomic_store_n(&release, 1, __ATOMIC_SEQ_CST);
    pthread_join(a, NULL);
    check(notOwner == -1, "objc_sync_exit from a thread that does not hold the lock returns -1");

    printf("counted %ld; %d of %d checks passed\n", counter, checks - failures, checks);
    return failures ? 1 : 0;
}
