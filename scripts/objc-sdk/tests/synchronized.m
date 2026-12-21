// Two threads each add 1000000 to one counter inside @synchronized on one object; the total is exact only if
// objc_sync_enter and objc_sync_exit really lock.
#include <pthread.h>
#include <stdio.h>
#import <objc/NSObject.h>

static NSObject *token;
static long counter = 0;

static void *work(void *unused) {
    (void)unused;
    for (int i = 0; i < 1000000; i++) {
        @synchronized(token) {
            counter++;
        }
    }
    return NULL;
}

int main(void) {
    token = [NSObject new];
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
