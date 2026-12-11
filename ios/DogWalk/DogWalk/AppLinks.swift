import Foundation

/// 對外連結。網頁版部署在 Vercel，隱私權政策頁就是網頁版的 /privacy（App Store Connect 也填這個網址）
enum AppLinks {
    static let privacyPolicy = URL(string: "https://dog-walk-tracker-roan.vercel.app/privacy")!
}
