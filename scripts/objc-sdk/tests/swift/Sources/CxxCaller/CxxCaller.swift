import CxxTwice

// CxxTwice is not noexcept, so Swift's C++ interop wraps this call in its exception trap scope unless
// patches/swift/0001 turns that scope off on wasm.
public func twice(_ value: Int32) -> Int32 {
    CxxTwice(value)
}
