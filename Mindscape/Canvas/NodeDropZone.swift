import CoreGraphics

/// 指针压在目标节点上的位置语义。
///
/// 节点的上沿 / 下沿是「换序带」，中间是「挂到它下面」：
/// 把节点拖到兄弟节点的正中间，就是想让它变成对方的子节点；
/// 只擦到上沿 / 下沿，才是想排到对方前面 / 后面。
/// 思维导图里这两种意图都要能用一次拖动表达，所以按竖直落点分带。
enum NodeDropZone: Equatable {
    /// 插到目标之前（同级换序）
    case before
    /// 挂成目标的子节点
    case into
    /// 插到目标之后（同级换序）
    case after

    /// 上 / 下各占节点高度的 30%，中间 40% 留给「挂成子节点」。
    /// 中间带必须够宽：把节点拖到目标正中间是最自然的「变成它下级」手势。
    static let edgeBand: CGFloat = 0.3

    /// - Parameters:
    ///   - frame: 目标节点当前的位置（世界坐标）
    ///   - point: 指针位置（世界坐标）
    ///   - forceReorder: 按住 ⌥ 时强制走换序，落到哪一半就插到前 / 后
    static func resolve(
        in frame: CGRect,
        at point: CGPoint,
        forceReorder: Bool = false
    ) -> NodeDropZone {
        guard frame.height > 0 else { return .into }
        let ratio = (point.y - frame.minY) / frame.height
        if forceReorder {
            return ratio > 0.5 ? .after : .before
        }
        if ratio < edgeBand { return .before }
        if ratio > 1 - edgeBand { return .after }
        return .into
    }
}
