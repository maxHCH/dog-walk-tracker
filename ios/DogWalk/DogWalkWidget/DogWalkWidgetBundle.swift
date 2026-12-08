import SwiftUI
import WidgetKit

// Widget Extension 的進入點。目前只有散步中的 Live Activity，
// 之後要加主畫面小工具（例如本週散步次數）也是放在這裡。
@main
struct DogWalkWidgetBundle: WidgetBundle {
    var body: some Widget {
        WalkLiveActivityWidget()
    }
}
