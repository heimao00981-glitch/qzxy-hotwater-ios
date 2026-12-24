import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var session: Session?
    @Published var balance: String = "?"
    @Published var using: Bool = false
    @Published var usingText: String = ""
    @Published var signed: Bool? = nil
    @Published var snCode: String
    @Published var busy: Bool = false
    @Published var showAlert: Bool = false
    @Published var alertTitle: String = ""
    @Published var alertText: String = ""
    @Published var showBills: Bool = false
    @Published var bills: [String] = []

    private var orderNo: String?

    init() {
        if let data = UserDefaults.standard.data(forKey: "session"),
           let s = try? JSONDecoder().decode(Session.self, from: data) {
            session = s
        } else {
            session = nil
        }
        snCode = UserDefaults.standard.string(forKey: "snCode") ?? ""
        orderNo = UserDefaults.standard.string(forKey: "orderNo")
    }

    private func saveSession() {
        if let s = session, let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: "session")
        } else {
            UserDefaults.standard.removeObject(forKey: "session")
        }
    }

    private func saveOrder(_ no: String?) {
        orderNo = no
        if let no = no {
            UserDefaults.standard.set(no, forKey: "orderNo")
        } else {
            UserDefaults.standard.removeObject(forKey: "orderNo")
        }
    }

    func setAlert(_ title: String, _ text: String) {
        alertTitle = title
        alertText = text
        showAlert = true
    }

    private func handle(_ error: Error, fallbackTitle: String = "出错了") {
        if let ae = error as? ApiError, case .session(let m) = ae {
            session = nil
            saveSession()
            setAlert("登录已失效", m + "，请重新登录")
        } else {
            setAlert(fallbackTitle, error.localizedDescription)
        }
    }

    // MARK: - 登录 / 退出

    func login(phone: String, password: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let s = try await ApiClient.login(phone: phone, password: password)
            session = s
            saveSession()
            await refresh()
        } catch {
            handle(error, fallbackTitle: "登录失败")
        }
    }

    func logout() {
        session = nil
        saveOrder(nil)
        saveSession()
        balance = "?"
        using = false
        usingText = ""
        signed = nil
        bills = []
        showBills = false
    }

    func setSn(_ v: String) {
        snCode = v
        UserDefaults.standard.set(v, forKey: "snCode")
    }

    // MARK: - 刷新

    func refresh() async {
        guard let s = session else { return }
        do {
            let snap = try await ApiClient.snapshot(s, sn: snCode)
            balance = snap.balance
            using = snap.using
            usingText = snap.usingText
            signed = snap.signed
            if let no = snap.orderNo {
                saveOrder(no)
            } else if !snap.using {
                saveOrder(nil)
            }
        } catch {
            handle(error, fallbackTitle: "刷新失败")
        }
    }

    private func refreshQuiet() async {
        guard let s = session else { return }
        if let snap = try? await ApiClient.snapshot(s, sn: snCode) {
            balance = snap.balance
            using = snap.using
            usingText = snap.usingText
            signed = snap.signed
            if let no = snap.orderNo {
                saveOrder(no)
            } else if !snap.using {
                saveOrder(nil)
            }
        }
    }

    // MARK: - 开热水

    func openWater() async {
        guard let s = session else { return }
        if snCode.isEmpty {
            setAlert("开热水", "还没设置设备码，点「修改设备码」填水表二维码上的编号")
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let no = try await ApiClient.openWater(s, sn: snCode)
            saveOrder(no)
            await refreshQuiet()
            setAlert("✅ 已开阀", "订单号：\(no)\n用完记得点「关热水」。")
        } catch {
            handle(error, fallbackTitle: "开阀失败")
        }
    }

    // MARK: - 关热水

    func closeWater() async {
        guard let s = session else { return }
        if snCode.isEmpty {
            setAlert("关热水", "还没设置设备码")
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let r = try await ApiClient.closeWater(s, sn: snCode, cachedNo: orderNo)
            saveOrder(nil)
            await refreshQuiet()
            var lines = ["订单号：\(r.orderNo)"]
            if let m = r.consumeMoney {
                if m > 0 {
                    let yuan = String(format: "%.2f", Double(m) / 1000.0)
                    lines.append("本次消费 ¥\(yuan)")
                    lines.append(signed == true ? "服务端已结算，按签约的微信免密代扣自动扣款" : "服务端已结算")
                } else {
                    lines.append("本次未产生费用")
                }
            }
            if !r.closed { lines.append("服务端还没确认关完，稍后再看余额") }
            setAlert(r.closed ? "✅ 已关水" : "⏳ 关水请求已发", lines.joined(separator: "\n"))
        } catch {
            handle(error, fallbackTitle: "关热水失败")
        }
    }

    // MARK: - 账单

    func loadBills() async {
        guard let s = session else { return }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            bills = try await ApiClient.billList(s)
            if bills.isEmpty {
                setAlert("本月账单", "这个月还没有账单")
                return
            }
            showBills = true
        } catch {
            handle(error, fallbackTitle: "账单查询失败")
        }
    }
}
