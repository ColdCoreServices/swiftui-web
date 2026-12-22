// Swift emits this static inline function into its own object, so its @catch catches only if swift-frontend's
// backend keeps WebAssembly exception handlers.
static inline int GuardedCatch(void (*fn)(void)) {
    @try {
        fn();
    } @catch (id thrown) {
        return 1;
    }
    return 0;
}

void GuardedThrow(void);
