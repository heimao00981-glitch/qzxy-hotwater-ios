import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var session: Session?
    @Published var balance: String = "?"
    @Published var using: Bool = false
    @Published var usingText: String = ""
    @Published var signed: Bool? = nil
    @Published var deviceName: String = ""
    @Published var commType: Int? = nil
    @Published var snCode: String
    @Published var busy: Bool = false
    @Published var showAlert: Bool = false
    @Published var alertTitle: String = ""
    @Published var alertText: String = ""
    @Published var showBills: Bool = false
    @Published var bills: [String] = []
    @Published var snCandidates: [SnChoice] = []
    @Published var scanningBills: Bool = false

    // 饮水机（汉拓 HENTRE，独立后端、独立分页）
    @Published var drinkDid: String
    @Published var drink: DrinkDevice?
    @Published var drinkBusy: Bool = false
    @Published var drinkError: String = ""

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
        drinkDid = UserDefaults.standard.string(forKey: "drinkDid") ?? HentreClient.defaultDid
    }

    // MARK: - 饮水机（只读：设备 / 在线 / 费率 / 累计用量）

    func setDrinkDid(_ v: String) {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        drinkDid = t
        UserDefaults.standard.set(t, forKey: "drinkDid")
    }

    func refreshDrink() async {
        guard !drinkBusy else { return }
        drinkBusy = true
        defer { drinkBusy = false }
        do {
            drink = try await HentreClient.schema(did: drinkDid)
            drinkError = ""
        } catch {
            drinkError = error.localizedDescription
        }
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
        deviceName = ""
        commType = nil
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
            if deviceName.isEmpty, !snCode.isEmpty, let info = await ApiClient.deviceInfo(s, sn: snCode) {
                deviceName = info.name
                commType = info.commType
            }
        } catch {
            handle(error, fallbackTitle: "刷新失败")
        }
    }

    // MARK: - 设备码绑定

    /// 扫到二维码后的入口：能解析出设备号就去服务端查一次，查到了才算绑定成功
    func applyScan(_ raw: String) async {
        guard let code = ApiClient.parseSnCode(raw) else {
            let short = raw.count > 70 ? String(raw.prefix(70)) + "…" : raw
            setAlert("这不是设备码", "扫到的内容：\(short)\n\n要扫的是水表上那张「扫码用水」贴纸，内容长这样：\nKLCXKJ-Water,G,159084186513\n最后那串 12 位数字才是设备码。")
            return
        }
        await bindSn(code)
    }

    func bindSn(_ code: String) async {
        guard let s = session else { return }
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.isEmpty {
            setAlert("绑定设备", "设备号是空的")
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if let info = await ApiClient.deviceInfo(s, sn: c) {
            setSn(info.sn.isEmpty ? c : info.sn)
            deviceName = info.name
            commType = info.commType
            await refresh()
            var lines = ["设备：\(info.name.isEmpty ? "（服务端没给名称）" : info.name)"]
            if let ct = info.commType {
                lines.append("通信类型：\(ct == 4 ? "4G 网络型（服务端直接下发，不碰蓝牙）" : "类型 \(ct)")")
            }
            setAlert("✅ 设备码已设置", lines.joined(separator: "\n"))
        } else {
            // 查不到也可能是接口临时抽风：先存下来，别让用户白扫
            setSn(c)
            setAlert("设备号没查到", "服务端没返回 \(c) 对应的水表。可能是抄错了一位，也可能这个号还没录入平台；已先存下，刷新会重试。")
        }
    }

    /// 没贴纸时的退路：翻最近几个月的账单，逐条查详情里的 deviceSnCode
    func discoverSnFromBills() async {
        guard let s = session else { return }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var found: [SnChoice] = []
        var seen = Set<String>()
        for i in 0..<6 {
            let m = ApiClient.monthString(i)
            guard let items = try? await ApiClient.billItems(s, month: m), !items.isEmpty else { continue }
            for it in items.reversed() {
                if it.orderId.isEmpty { continue }
                guard let d = await ApiClient.billDetail(s, orderId: it.orderId, consumeDate: it.consumeDate),
                      !d.sn.isEmpty else { continue }
                let key = d.sn.uppercased()
                if seen.insert(key).inserted {
                    found.append(SnChoice(sn: d.sn, desc: d.desc.isEmpty ? it.desc : d.desc))
                }
            }
            if !found.isEmpty { break }
        }
        snCandidates = found
        if found.isEmpty {
            setAlert("账单里没找到设备码", "最近 6 个月的账单里都没查到 deviceSnCode。可能是这个账号还没在本项目下产生过账单。")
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
            var arr: [String] = []
            for i in 0..<4 {
                let items = try await ApiClient.billItems(s, month: ApiClient.monthString(i))
                if !items.isEmpty {
                    arr = items.map { "\($0.consumeDate)  ¥\($0.money)  \($0.desc)" }
                    break
                }
            }
            bills = arr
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
