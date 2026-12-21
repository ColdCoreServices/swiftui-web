// Swift on the threads SDK. Two pthreads released together first use a class whose Swift metadata is initialized at
// run time (a subclass of a generic NSObject subclass), so its realization races, and send it an @objc method; then,
// released together again, they each add 1 to one counter 1000000 times under objc_sync_enter. The results are exact
// only if the threads stdlib, libobjc's locks and the shared memory work together.
import ObjectiveC
import WASILibc
import wasi_pthread

class Base<T>: NSObject {}

final class Derived: Base<Int> {
    @objc dynamic func one() -> Int { 1 }
}

let threadCount = 2
let sends = 100_000
let increments = 1_000_000

// Shared state lives behind pointers: Swift's exclusivity checks would trap on two threads modifying one global.
let gateLock = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
let gateOpened = UnsafeMutablePointer<pthread_cond_t>.allocate(capacity: 1)
let arrivals = UnsafeMutablePointer<Int>.allocate(capacity: 1)
let sums = UnsafeMutablePointer<Int>.allocate(capacity: threadCount)
let counter = UnsafeMutablePointer<Int>.allocate(capacity: 1)
let lock = NSObject()
pthread_mutex_init(gateLock, nil)
pthread_cond_init(gateOpened, nil)
arrivals.initialize(to: 0)
sums.initialize(repeating: 0, count: threadCount)
counter.initialize(to: 0)

/// Returns once every thread has called it `round` times, so the threads start each phase together.
func gate(_ round: Int) {
    pthread_mutex_lock(gateLock)
    arrivals.pointee += 1
    if arrivals.pointee == round * threadCount {
        pthread_cond_broadcast(gateOpened)
    }
    while arrivals.pointee < round * threadCount {
        pthread_cond_wait(gateOpened, gateLock)
    }
    pthread_mutex_unlock(gateLock)
}

func work(_ index: Int) {
    gate(1)
    let object = Derived()
    var sum = 0
    for _ in 0..<sends {
        sum += object.one()
    }
    sums[index] = sum

    gate(2)
    for _ in 0..<increments {
        objc_sync_enter(lock)
        counter.pointee += 1
        objc_sync_exit(lock)
    }
}

var threads = [pthread_t?](repeating: nil, count: threadCount)
for index in 0..<threadCount {
    let result = pthread_create(&threads[index], nil, { context in
        work(Int(bitPattern: context) - 1)
        return nil
    }, UnsafeMutableRawPointer(bitPattern: index + 1))
    precondition(result == 0, "pthread_create failed with \(result)")
}
for thread in threads {
    pthread_join(thread!, nil)
}

let sendsMatch = (0..<threadCount).allSatisfy { sums[$0] == sends }
print("Derived.one() summed to \((0..<threadCount).map { sums[$0] }) of \(sends) each; counted \(counter.pointee)")
exit(sendsMatch && counter.pointee == threadCount * increments ? 0 : 1)
