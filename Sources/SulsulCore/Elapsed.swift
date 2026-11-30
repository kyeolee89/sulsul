import Foundation

extension Date {
    /// 이 시각부터 지금까지 흐른 시간(ms).
    public var elapsedMilliseconds: Int {
        Int(Date().timeIntervalSince(self) * 1000)
    }
}
