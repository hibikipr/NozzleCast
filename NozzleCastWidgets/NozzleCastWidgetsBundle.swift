import WidgetKit
import SwiftUI

@main
struct NozzleCastWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PrintActivityWidget()
        AMSWidget()
        FilamentStockWidget()
        PrintStatusWidget()
        ScanSpoolControl()
        ChamberLightControl()
        LiveCameraControl()
    }
}
