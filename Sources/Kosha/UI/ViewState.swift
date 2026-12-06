import Combine
import SwiftUI

/// View-local state, like SwiftUI's @State, built on @StateObject.
/// The Command Line Tools on some Macs lack the SwiftUI macro plug-in that
/// @State needs on newer SDKs; this wrapper needs no macros, so Kosha builds
/// with or without Xcode. Use it exactly like @State:
///   @ViewState private var showSheet = false
///   .sheet(isPresented: $showSheet) { ... }
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Box(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        let box = box
        return Binding(get: { box.value }, set: { box.value = $0 })
    }
}
