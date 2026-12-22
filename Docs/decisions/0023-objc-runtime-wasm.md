# 0023 — An Objective-C runtime for wasm, and a toolchain with interop on

Date: 2026-10-14
Status: **the SDK is published and CI builds and plays the unmodified 2048 with it** — swift-objc-wasm
[v0.1.1](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.1)
(`swift-6.3.3-RELEASE_wasm-objc.artifactbundle.tar.gz`, sha256
`d493aecef947d8a8a4d224264ace14d28a423677d949bcd756838c3080638328`, 659 MB), installed by URL and
checksum in `ci.yml`'s browser job (2026-10-17). Since 2026-12-03 every workflow pins
[v0.1.3](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.3) (sha256
`319919bbbe5c2b4e9329ba562fa71dd64131dd6d683b50abfafd2492b5e1e5af`, 659 MB). Its compiler
patches accept a metatype `T()` on an `@objc dynamic` init (Clendar's SwiftyFORM, GistHub's
Runestone) and fix the IceCubes Env crash. An objc --ios sweep against the same main went from
8,938 errors to 8,383. Since 2026-12-04 every workflow pins
[v0.1.5](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.5) (sha256
`74ede0fc83d194f65faec69396c602fd2ca01f79d247a230533b1099303841e6`, 659 MB). It adds patch 0006
(an isolated deinit of a generic class, which crashed IceCubes' MediaUI and Gem), turns off
the frontend's AST verifier (which only debug compilers run, and which aborted on the
ComposableArchitecture apps), and adds patch 0007: a message to nil in an optimized build
answers zero through a nil IMP of the call's own type, where it used to trap on WebAssembly's
indirect-call type check (issue 578, the release-built 2048 demo). An objc --ios sweep of main
on v0.1.4 (v0.1.5 without 0007) went from 8,563 errors to 7,059. Since 2026-12-04 every workflow pins
[v0.1.6](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.6) (sha256
`79e29e04c101ba77a1e960e42b16b3806c5e18d5ce28b991e840af969657b898`). It adds patch 0008: on
wasm, where iOS availability is inactive, a declaration obsoleted on iOS yields in name lookup to
one of the same name that is not, as it does on an iPhone past the obsoleting version
(PerceptionCore's `Bindable` and SwiftUI's in the ComposableArchitecture apps); and patch 0009:
an `@IBAction` takes zero to two parameters, as on iOS (Clendar). An objc --ios sweep of main
on v0.1.6 went from 5,334 errors to 5,019 (EhPanda 533 to 262).
Since 2026-12-05 every workflow pins
[v0.1.7](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.7) (sha256
`1b70143f12e239998f8940d4fae9c12943f1d848f2f5c6e7514ca38894db3653`). It adds patch 0010:
CGFloat may also live in a module named `WebCGFloat`, which converts to and from Double
implicitly (SE-0307), bridges trivially, and is what a C `typedef double CGFloat` imports as
when no CoreGraphics module is loaded (decision 0027: WebGraphics' CGFloat struct, for GRDB and
PureSwiftUI, which overload on both).
Since 2026-12-13 every workflow pins
[v0.1.8](https://github.com/iamcgn/swift-objc-wasm/releases/tag/v0.1.8) (sha256
`3153d13547fdf675871a548447fa15512b10df3fe0bed568c9cd1d89991d8aa2`), the first release that
swiftui-web's objc-sdk-build workflow published itself. It adds libxml2 with its HTML parser and
Apple's `libxml2` module, linked only into an app that imports it (EhPanda's Kanna); the sweep
builds Kanna's system `libxml2` target against that module.

## The requirement

Decision 0021 left SwiftUI-2048 at "every file but `AppDelegate.swift`": `@objc func newGame`
and `#selector(newGame(_:))` cannot compile for wasm because the wasm Swift compiler and
standard library are built without Objective-C interop, and forcing `-enable-objc-interop`
aborted the frontend. Route 1 of that decision — a runtime for wasm and a toolchain built
with interop on — is now built, in a sibling project:
[`~/Development/swift-objc-wasm`](../../../Development/swift-objc-wasm) (its `PLAN.md` and
`README.md` are the authority on the toolchain side).

## What was chosen (the model from the swift.org interop thread)

The Darwin model, kept whole: every Swift class is an Objective-C class, `NSObject` is the
root, the compilers keep emitting Apple's objc4-format class metadata, and a new runtime
(`libobjc-wasm`, C with a Foundation-lite `NSObject`) implements the objc4 ABI and API on
`wasm32-unknown-wasip1`. GNUstep's libobjc2 was not used: it would need a different metadata
emitter in the Swift compiler and its class layout conflicts with Swift's.

Two facts shaped the compiler patches. The abort was clang's section-name switch
(`CGObjCCommonMac::GetSectionName`) having no WebAssembly case. And WebAssembly type-checks
every indirect call, so `objc_msgSend` cannot exist: both compilers now emit
`IMP imp = objc_msgLookup(receiver, selector)` followed by a call with the message's own
signature (clang adds a nil-receiver skip). Metadata is found through `__start_`/`__stop_`
section symbols; lists are marked `llvm.used` so `wasm-ld --gc-sections` keeps them.

## What this package does with it

- `scripts/build-wasm.sh` honours `SWIFTUIWEB_WASM_SDK` (`swift-6.3.3-RELEASE_wasm-objc`
  for the apps that need `@objc`). The stock SDK keeps working for everything else: every
  change is behind `canImport(ObjectiveC)`.
- `WebFoundation` re-exports the `ObjectiveC` module on wasm when the SDK has one, so
  `Selector`, `NSObject` and `NSObjectProtocol` are the real ones; the stand-ins stay for
  builds without a runtime. Guards that meant "Apple's Foundation" (`NSItemProvider`,
  `NSUserActivity`, the pasteboard and drag providers) now say `canImport(Darwin)`.
  `NSStringFromClass`/`NSClassFromString` exist on wasm with the runtime.
- `UIResponder` is rooted at `NSObject` (`UIResponderBase`), so `responds(to:)`,
  `perform(_:with:)` and target-action work on every responder; its standard edit actions are
  `@objc`. `canPerformAction(_:withSender:)`, `target(forAction:withSender:)`,
  `buildMenu(with:)` and `validate(_:)` are added.
- `UIColor`, `UIFont` and `UIImage` are rooted at `NSObject` too (`UIObjectBase`), so an
  `@objc` method or protocol can take or return them (CVCalendar's appearance delegate). With
  the runtime they compare and hash by `isEqual(_:)` and `hash`, and `UIImage` is `NSCopying`;
  without it they keep their `Hashable` conformances.
- `CALayer` is rooted at `NSObject` too (`CALayerBase`), and `UIView.display(_:)` is `@objc`, so
  `#selector(display(_:))` names the layer delegate's method (Gifu). A key a layer has no
  property for keeps what `setValue(_:forKey:)` sets under it, as Core Animation's does.
- `UICommand` (selector actions) is `UIKeyCommand`'s superclass; `UIKeyCommand` keeps the
  closure form and gains UIKit's selector initializers. A key command's selector is sent
  down the responder chain from the key responder, the application and the app delegate last
  (Events/Keyboard.swift).
- `UIMenuSystem.main` and `UIMenuBuilder` (Containers/MenuBuilder.swift): the standard menus
  (`UIMenu.Identifier.file`, `.edit`, `.format`, `.view`, `.window`, `.help`, …) are built once
  the app has launched, through `buildMenu(with:)` on the application and the delegate; their
  key commands are matched after the responder chain's own. A page has no menu bar to show.
- `UIApplicationDelegate` has no `init()` requirement with the runtime: the launch
  instantiates the delegate class as UIKit does, and `UIApplicationMain(_:_:_:_:)` (what
  `@UIApplicationMain` expands to; the compiler is patched to call a Swift one when there is
  no Foundation `NSString`) resolves the class by name.
- `UIScene`'s identity `Hashable` comes from `NSObject` with the runtime.

## Evidence

`Playwright/2048-probe.mjs` against `scripts/build-wasm.sh Apps --debug --product SwiftUI2048`
with `SWIFTUIWEB_WASM_SDK=swift-6.3.3-RELEASE_wasm-objc`: the unmodified app launches (the
title and two starting tiles), four swipes move the tiles, ⌘N starts a new game (two tiles
again), no console or page errors — `full_app_pass: true` (2026-10-14, report under
`.build/apps/2048`). Native macOS: the root suite (606 tests) and UIKitWeb's (193) pass; the
stock wasm SDK still builds `SwiftUIWebCanvas`.

Rerun 2026-10-15 on the v1 SDK as it ships (CoreFoundation is not in it; the bundle rebuilt
from scratch, the four upstream pins verified unchanged): five consecutive probe runs pass on
a clean commit. Two library defects stood between the first pass and this one, both ours and
neither in the app's sources: `UIKeyCommand` matched its input string exactly, so the app's
`input: "N"` never met the ⌘N the browser reports as the key `n` (UIKit matches a letter in
either case; Shift is a modifier flag), and the UIKit scene did not count a hosted SwiftUI
animation that a render had just started, so a new game begun while the frame loop was idle
drew the cleared board and stopped until the next input (`UIKitScene.isAnimating` now asks the
hosting views). The first pass had coincided with a swipe's animation still running.

Compiler-level evidence lives with the runtime (`tests/compiler-checks.sh` in swift-objc-wasm,
2026-10-15): with interop off the patched compilers emit the same IR as the stock 6.3.3
toolchain for wasm32 (`llvm-diff`), and the Darwin `swift/test/IRGen/objc_*` lit tests pass
with the patched frontend (60 passed, 1 expected failure, 25 unsupported, one passing by hand
for want of a resource dir). The plan's curated `Interpreter/objc_*` list turned out empty:
every one of those tests imports Foundation, which the v1 SDK does not carry.

Rerun 2026-10-15 (evening) against the bundle assembled from swift-objc-wasm's release-prep
commit 828cbce (swift-objc-wasm history was rewritten before publishing; v0.1.0 is tagged at 583edf0) (license files, SPDX headers, rewritten objc4 comments; the bundle now carries
`LICENSE.txt`, `THIRD_PARTY_NOTICES.md` and a `VERSION` stamp): the 2048 bundle builds, the
four upstream pins are unchanged, three consecutive probe runs pass, on this branch at
fbb333cf with a clean tree.

## Limits, in the order they will matter

- The SDK is a release of a sibling project, not swift.org's: CI installs it from the
  v0.1.1 asset with its checksum, then builds and probes SwiftUI-2048 with
  `SWIFTUIWEB_WASM_SDK=swift-6.3.3-RELEASE_wasm-objc` as the last app step of the browser job
  (macOS arm64, the swiftly 6.3.3 toolchain; the bundle brings its own patched compilers).
  Everything else in CI keeps the stock SDK. The 659 MB download is not cached — the workflow
  caches no SDK — and a second machine installing from the URL is what that step is.
- No bridging of `String`, `Array`, `Dictionary` or `Error` to Foundation classes without a
  Foundation, apart from `String as NSString` over WebFoundation's own `NSString` (2026-11-02:
  the patched compiler takes a *single* declaration named `NSString` found through the module
  named Foundation as Apple's Foundation being present and emits `@UIApplicationMain`'s entry
  against UIKit's Objective-C module, which this SDK has not — `emitArtificialTopLevel`
  asserted in CI, 2026-10-22 and again for a typealias on 2026-11-02; the Foundation shadow
  declares an uncallable `NSString(_: Never)` function beside it so that lookup finds two),
  no Objective-C exceptions, no
  corelibs Foundation, XCTest or Swift Testing in the interop SDK, single-threaded only.
  Decided 2026-10-15: that stays so for v1; v1.5 bridges `String` over the runtime's small
  `NSString` in WebFoundation; the eventual direction is corelibs Foundation rebuilt with interop
  on, taken as its own decision when it is scheduled.
- 2026-11-04, `@objc` signatures: `Array`, `Dictionary`, `Set`, `Date`, `URL`, `Data` and `UUID`
  conform to `_ObjectiveCBridgeable` on this SDK, over small `NSObject` holders of the Swift
  value in WebFoundation (ObjectiveCBridging.swift), `NSObject` gains an `@objc` `description`
  (the runtime header's uses Foundation's `NSString`, so the compiler drops it and apps'
  `override var description` overrode nothing), and `NSError` is rooted at `NSObject`, so
  `@objc` members that take or return them compile (RevenueCat's API surface). The holders are
  not Foundation's classes: Objective-C code cannot read them, and they only carry values between
  Swift `@objc` members.
- 2026-11-10, `description`: the header's is dropped only where no module named Foundation is
  loaded; an app or package that imports the Foundation shadow imports it as `String`, beside
  WebFoundation's, so `override var description` matched two declarations and reading it was
  ambiguous (combine-schedulers' Timer, RevenueCat's models). swift-objc-wasm's
  `ObjectiveC.apinotes` (its #1) makes Swift see the runtime's as `__description`; CI adds the file
  to the installed v0.1.1 SDK (`scripts/objc-sdk/add-api-notes.sh`) until a release carries it.
- 2026-11-13, Foundation's classes: `NSNumber` (so `NSDecimalNumber`, and `Decimal`, which
  bridges to it), `UserDefaults`, `NotificationCenter`, `Bundle`, `FileManager`, `URLSession`,
  `Timer` and `RunLoop` are rooted at `NSObject` on this SDK, as Apple's are, through
  WebFoundation's `_WebObjectBase` (an empty class on the stock SDK), so `@objc` members that take
  or return them compile (RevenueCat's `with(userDefaults:)` and `pricePerDay`). `Notification`
  bridges in a value holder like `Date`, so a selector observer's method takes it and
  `addObserver(_:selector:name:object:)` passes it; `Timer` gains the target-action
  `scheduledTimer(timeInterval:target:selector:userInfo:repeats:)`, which passes the timer.
- 2026-11-13, RevenueCat and Gifu: `URLResponse` is an `NSObject` under the runtime, as
  Foundation's is, so types holding one synthesize `Equatable`; `NSError.UserInfoKey` is
  `NSString` there, as it is on Apple platforms, so overloads on `[NSError.UserInfoKey: Any]`
  and `[String: Any]` stay two functions. `UTType(_:)` is failable on both SDKs, as Apple's is
  (nil for an empty identifier).
- 2026-11-13, Inject and RevenueCat: with `Bundle` an `NSObject`, `bundle.load()` found
  `NSObject`'s class `load` and Inject's `Bundle(path:)?.load()` stopped compiling, so `Bundle`
  has its instance `load()` (true only for the app's own bundle, whose code is the running
  module), `isLoaded`, `unload()` and `loadAndReturnError()`. `NSErrorDomain` is `NSString` under
  the runtime and `String` without it, like `UserInfoKey`. `SKRequest` carries the delegate, as
  StoreKit's does, so `SKReceiptRefreshRequest` (which fails: no App Store receipt on the web)
  takes any `SKRequestDelegate`.
- 2026-11-14, RevenueCat's bridging: under the runtime `NSString` is an `NSObject`, as Foundation's
  is, so `key as NSString` fills a `[String: NSObject]`; the number types (`Int`, the sized
  integers, `Double`, `Float`, `Bool`) bridge to `NSNumber`, so `count as NSNumber` converts and
  `number as? Int` succeeds when the number holds the value exactly (SE-0170), `as!` truncating.
  `CFGetTypeID` tells a boolean number from the others (`CFBooleanGetTypeID`), on both SDKs.
  `SKPaymentQueue.presentCodeRedemptionSheet` is `@objc`, and StoreKit re-exports UIKit on wasm
  (and WebFoundationFormats under that trait), as iOS's StoreKit brings UIKit and Foundation.
  `UIFont(name:size:)`, `familyNames` and `fontNames(forFamilyName:)` are callable from any
  context, as UIKit's are.
- 2026-11-14, prices and dates: under the runtime `NSDecimalNumber` is a subclass of `NSNumber`,
  as Foundation's is, and `Decimal` bridges to it, so `product.price as Decimal` converts (the
  compiler reads a bridge to `NSNumber` itself as a checked cast, SE-0170). `NSNumber` is open
  for it only under the runtime; without it, it stays final and `NSDecimalNumber` its alias. `Date`
  bridges to an `NSDate` object, so `date as NSDate` fills a `[String: NSObject]` (RevenueCat's
  subscriber attributes); Core Data's predicates read an `NSDate` argument as its date.
- 2026-11-14, hashables and errors: `AnyHashable` bridges to `NSObject`, as Foundation's does,
  so an `[AnyHashable: Any]` can be an `@objc` parameter (RevenueCat's AppsFlyer conversion data).
  An object stays itself, a bridged value becomes its object, anything else is boxed. `NSError`'s
  `init(domain:code:userInfo:)` is `required` under the runtime, so a generic `Result: NSError`
  can be made from its metatype, as an imported class's initializer can; a subclass with
  initializers of its own provides that one too.
- 2026-11-25, the compiler's own checks: v0.1.1's compiler is built with assertions, and in
  SILGen those builds verify every type lowering, which release compilers never do. Swift
  6.3.3's lexical-lifetime check aborts the build of Hipstapaper's V3Style (#343), where a
  release compiler would go on. `scripts/objc-sdk/add-api-notes.sh` adds `-Xllvm
  -type-lowering-disable-verification` to the installed SDK's toolset, which skips that check and
  leaves the SIL as it was; a release built without assertions, or with the flag in its
  toolset, makes the step a no-op.
- `#selector`-based `UIKeyCommand`s do nothing on builds without the runtime; the closure
  form works everywhere.
- With the runtime, `UIView.init()` and `UIViewController.init()` are `@objc dynamic`, as
  UIKit's `-init` is sent as a message. swift-objc-wasm patch 0005 then lets a metatype value
  construct with them (`View()` on a `UIView`-constrained generic in Runestone, `T()` on a view
  controller type in SwiftyFORM), and the subclass's initializer runs. A compiler without that
  patch still asks for `required` there, as before. Without the runtime they stay
  vtable-dispatched, and decision 0014 still keeps `UIResponder.init()` non-required.
- 2026-12-01, building the SDK here: `.github/workflows/objc-sdk-build.yml` builds a
  swift-objc-wasm commit on the self-hosted laptop-sweep Mac (the patched host compiler,
  libobjc-wasm, the wasm stdlib with interop, the artifactbundle), runs that repo's runtime,
  compiler, portability and end-to-end checks, and keeps the bundle with its checksum and
  release notes as an artifact and in `~/swift-objc-wasm-releases/<version>` on the Mac. It
  reuses the Mac's swift-source build tree, so a new patch rebuilds only what it touches.
  Coverage's `unreleased` input sweeps with such a bundle before it is released; CI and the
  other workflows move to a version once its release exists.
- 2026-12-22, exceptions in the threads SDK (`objc-sdk-threads.yml`, `scripts/objc-sdk/threads`,
  `scripts/objc-sdk/patches`): SwiftPM passes the toolset's C options to swiftc as `-Xcc`, so the
  clang importer builds its modules with `-fwasm-exceptions`, and swift-frontend applies only its
  own `-Xllvm` options. The toolset's swift options therefore carry `-Xllvm -wasm-enable-eh`,
  without which LLVM's WebAssembly target aborts, and `-Xllvm -wasm-use-legacy-eh=false`, so the
  handlers Swift's objects keep use the same exnref instructions as the C and C++ objects. This
  repository's `scripts/objc-sdk/patches/llvm-project/0004` (upstream's order) makes the backend
  take the wasm model from `-wasm-enable-eh`, so the `@catch` of a header inline function that
  Swift compiles into its own object still catches. Its `scripts/objc-sdk/patches/swift/0001`
  keeps Swift's own C++-interop trap blocks off on wasm, as on Windows MSVC, because the backend
  crashes on their landingpad: under C++ interop, a C++ or Objective-C exception that reaches a
  Swift frame unwinds through it instead of trapping. C++ interop compiles but does not link yet
  (the SDK has no `libswiftCxx`), so the test package's `CxxCaller` is a library that no product
  links, and building it proves the compile. sourcekitd, which SourceKit-LSP runs, clears
  `-Xllvm` options (`ide::initCompilerInvocation` in swift's `lib/IDETool/CompilerInvocation.cpp`),
  so sourcekitd stops whenever it builds a clang module for this SDK: on Linux it runs inside
  SourceKit-LSP, which exits with it; on macOS SourceKit-LSP shows "Restoring functionality" and
  restarts it, and it stops again.
