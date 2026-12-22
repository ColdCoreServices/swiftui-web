// Two threads each add 1000000 to one counter under one mutex; the total is exact only if the lock holds.
#include <pthread.h>
#include <stdio.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static long counter = 0;

static void *work(void *unused) {
    (void)unused;
    for (int i = 0; i < 1000000; i++) {
        pthread_mutex_lock(&lock);
        counter++;
        pthread_mutex_unlock(&lock);
    }
    return NULL;
}

int main(void) {
    pthread_t first, second;
    if (pthread_create(&first, NULL, work, NULL) || pthread_create(&second, NULL, work, NULL)) {
        printf("pthread_create failed\n");
        return 1;
    }
    pthread_join(first, NULL);
    pthread_join(second, NULL);
    printf("counted %ld\n", counter);
    return counter == 2000000 ? 0 : 1;
}
