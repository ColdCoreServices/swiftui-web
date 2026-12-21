// Swift on the threads SDK: two pthreads change one Swift subclass of NSObject under objc_sync_enter, and the count is
// exact only if the threads stdlib, libobjc's locks and the shared memory all work together.
import ObjectiveC
import WASILibc

final class Counter: NSObject {
    var value = 0
}

let counter = Counter()

func count() {
    for _ in 0..<100_000 {
        objc_sync_enter(counter)
        counter.value += 1
        objc_sync_exit(counter)
    }
}

var threads = [pthread_t?](repeating: nil, count: 2)
for index in threads.indices {
    let result = pthread_create(&threads[index], nil, { _ in
        count()
        return nil
    }, nil)
    precondition(result == 0, "pthread_create failed with \(result)")
}
for thread in threads {
    pthread_join(thread!, nil)
}
print("counted \(counter.value)")
exit(counter.value == 200_000 ? 0 : 1)
