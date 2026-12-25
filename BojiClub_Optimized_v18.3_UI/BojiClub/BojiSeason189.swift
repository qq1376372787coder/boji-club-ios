import SwiftUI
import UIKit

// MARK: - BUILD189 #4：社区 / 赛季 / 勋章共用的网络层
//
// 完全沿用 AccountService.cloudRequest（同一个 baseURL、Bearer 鉴权、X-Boji-Install、401 处理）。
// 接口还没上线时（404 / 405 / 501 / 503，或返回格式对不上）一律返回 .unavailable，页面显示「即将开放」，不报错、不崩溃。

enum BojiAPIResult189<Value> {
    case ok(Value)
    case unavailable
    case failed(String)
}

struct BojiOK189: Decodable { let ok: Bool? }

private struct BojiAPIFailure189: Decodable { let error: String }

@MainActor
enum BojiSocialAPI189 {
    static func encode<T: Encodable>(_ value: T) -> Data? { try? JSONEncoder().encode(value) }

    static func send<T: Decodable>(_ type: T.Type, account: AccountService, path: String, method: String = "GET", body: Data? = nil) async -> BojiAPIResult189<T> {
        guard let userID = account.user?.id else { return .failed("请先登录。") }
        // 预览账号不连真实服务器。
        guard !account.isPreviewAccount else { return .unavailable }
        do {
            let response = try await account.cloudRequest(path: path, method: method, body: body, expectedUserID: userID)
            if [404, 405, 501, 503].contains(response.statusCode) { return .unavailable }
            guard (200..<300).contains(response.statusCode) else {
                let message = (try? JSONDecoder().decode(BojiAPIFailure189.self, from: response.data))?.error
                return .failed(message ?? "服务暂时不可用，请稍后再试。")
            }
            guard let value = try? JSONDecoder().decode(T.self, from: response.data) else { return .unavailable }
            return .ok(value)
        } catch is CancellationError {
            return .failed("")
        } catch {
            return .failed(AppErrorText.message(error))
        }
    }
}
