import SwiftUI
import WidgetKit

@main
struct ScopedControlsBundle: WidgetBundle {
    var body: some Widget {
        RecordScreenControl()
        ScreenRecordLiveActivity()
    }
}
