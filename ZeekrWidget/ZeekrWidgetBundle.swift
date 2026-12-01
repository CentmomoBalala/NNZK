import WidgetKit
import SwiftUI

/// 极氪车控 · 原生小组件
/// 数据来源：relay 的 /api/widget（和 Scriptable 版同一份接口）
/// 关键点：小组件自己拉数据 → 不需要 App Group → 不需要主 App 的登录态
@main
struct ZeekrWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZeekrStatusWidget()
    }
}
