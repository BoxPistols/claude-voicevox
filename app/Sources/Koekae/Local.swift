import SwiftUI

/// 画面の中だけで使う値。
///
/// macOS 27のSDKでは`@State`がマクロになり、Xcodeを入れていないMacでは組み立てられない。
/// 中身の`State`は今までどおりの型なので、それを直接使う。
@propertyWrapper struct Local<Value>: DynamicProperty {
    private var state: State<Value>

    init(wrappedValue: Value) { state = State(initialValue: wrappedValue) }

    var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }
    var projectedValue: Binding<Value> { state.projectedValue }
}
