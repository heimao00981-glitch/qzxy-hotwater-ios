import Foundation
import CryptoKit

struct Session: Codable, Equatable {
    var telephone: String
    var userId: Int
    var loginCode: String
    var projectId: Int
    var accountId: Int
    var name: String
}

struct Snapshot {
    var balance: String
    var using: Bool
    var usingText: String
    var orderNo: String?
    /// true = 已签约微信免密代扣
    var signed: Bool?
}

struct DeviceInfo {
    var name: String
    var sn: String
    var mac: String
    var commType: Int?
}

struct BillItem {
    var orderId: String
    var consumeDate: String
    var money: String
    var desc: String
}

struct SnChoice: Identifiable {
    let id = UUID()
    var sn: String
    var desc: String
}

struct CloseResult {
    var orderNo: String
    var closed: Bool
    /// 本次消费，单位：厘（1 元 = 1000 厘）
    var consumeMoney: Int?
    /// 结算后剩余的预扣额，单位：厘
    var preDeductAfter: Int?
}

enum ApiError: Error, LocalizedError {
    case session(String)
    case msg(String)

    var errorDescription: String? {
        switch self {
        case .session(let m): return m
        case .msg(let m): return m
        }
    }
}

struct ApiClient {
    static let base = "https://v3-api.china-qzxy.cn"
    static let ver = "6.5.28"
    static let ps = "android"

    // MARK: - 基础

    static func encode(_ dict: [String: String]) -> String {
        var c = URLComponents()
        c.queryItems = dict.keys.sorted().map { URLQueryItem(name: $0, value: dict[$0] ?? "") }
        return c.percentEncodedQuery ?? ""
    }

    /// 官方算法：MD5 十六进制小写取末 10 位再大写
    static func encPassword(_ pw: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(pw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined().uppercased()
        return String(hex.suffix(10))
    }

    static func intVal(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    static func strVal(_ v: Any?) -> String? {
        guard let v = v, !(v is NSNull) else { return nil }
        return "\(v)"
    }

    static func call(_ method: String, _ path: String,
                     params: [String: String] = [:],
                     form: [String: String]? = nil) async throws -> [String: Any] {
        var urlStr = base + path
        if method == "GET" && !params.isEmpty { urlStr += "?" + encode(params) }
        guard let url = URL(string: urlStr) else { throw ApiError.msg("URL 构造失败") }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("Mozilla/5.0 (Linux; Android 14; AppleWebKit/537.36 Mobile Safari/537.36", forHTTPHeaderField: "User-Agent")
        if method == "POST" {
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = encode(form ?? [:]).data(using: .utf8)
        }

        let data: Data
        do {
            let (d, _) = try await URLSession.shared.data(for: req)
            data = d
        } catch {
            throw ApiError.msg("网络异常：\(error.localizedDescription)")
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            let text = String(data: data, encoding: .utf8) ?? ""
            if text.contains("405") {
                throw ApiError.msg("被阿里云 WAF 拦了（405），换 Wi-Fi/流量再试")
            }
            throw ApiError.msg("服务端返回非 JSON：\(text.prefix(80))")
        }
        guard let obj = parsed as? [String: Any] else {
            throw ApiError.msg("服务端返回结构异常")
        }
        return obj
    }

    @discardableResult
    static func must(_ j: [String: Any]) throws -> [String: Any] {
        let ok = (j["success"] as? Bool) ?? false
        let ec = intVal(j["errorCode"])
        if ok && (ec == nil || ec == 0) { return j }
        let msg = (j["errorMessage"] as? String) ?? (j["message"] as? String) ?? "请求失败"
        if ec == 8 || msg.contains("登录") || msg.contains("token") || msg.contains("失效")
            || msg.contains("过期") || msg.contains("认证") || msg.contains("未登录") || msg.contains("请重新") {
            throw ApiError.session(msg)
        }
        throw ApiError.msg(msg + (ec != nil ? "（errorCode \(ec!)）" : ""))
    }

    // MARK: - 会话参数

    static func authParams(_ s: Session) -> [String: String] {
        [
            "projectId": String(s.projectId),
            "userId": String(s.userId),
            "accountId": String(s.accountId),
            "loginCode": s.loginCode,
            "telephone": s.telephone,
            "telPhone": s.telephone,
            "phoneSystem": ps,
            "version": ver,
        ]
    }

    static func authForm(_ s: Session, _ extra: [String: String] = [:]) -> [String: String] {
        var f = authParams(s)
        for (k, v) in extra { f[k] = v }
        return f
    }

    // MARK: - 设备码

    /// 水表贴纸二维码内容形如 KLCXKJ-Water,G,159084186513（G=4G 型，M=蓝牙型）
    /// 最后一段 12 位数字就是设备号（snCode，同时也是 macAddress 的入口参数）
    static func parseSnCode(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.lowercased().hasPrefix("http") { return nil }
        let parts = s.components(separatedBy: CharacterSet(charactersIn: ",，;； \n\t")).filter { !$0.isEmpty }
        guard let last = parts.last else { return nil }
        let ok = last.range(of: "^[0-9A-Za-z]{6,32}$", options: .regularExpression) != nil
        return ok ? last.uppercased() : nil
    }

    /// /device/info/mac?macAddress=12位设备号 → 水表名称 / snCode / 通信类型
    static func deviceInfo(_ s: Session, sn: String) async -> DeviceInfo? {
        guard let j = try? await call("GET", "/device/info/mac", params: authForm(s, ["macAddress": sn])),
              (j["success"] as? Bool) == true,
              let d = j["data"] as? [String: Any] else { return nil }
        return DeviceInfo(name: (d["deviceName"] as? String) ?? "",
                          sn: strVal(d["snCode"]) ?? sn,
                          mac: (d["macAddress"] as? String) ?? "",
                          commType: intVal(d["communicationTypeId"]))
    }

    // MARK: - 登录

    static func login(phone: String, password: String) async throws -> Session {
        let j = try await call("POST", "/user/login", form: [
            "version": ver, "phoneSystem": ps, "telephone": phone,
            "password": encPassword(password), "type": "0",
        ])
        try must(j)
        guard let d = j["data"] as? [String: Any],
              let ua = d["userAccount"] as? [String: Any],
              let uid = intVal(d["userId"]),
              let pid = intVal(ua["projectId"]),
              let aid = intVal(ua["accountId"]),
              let code = d["loginCode"] as? String, !code.isEmpty else {
            throw ApiError.msg("登录响应缺字段")
        }
        return Session(telephone: phone, userId: uid, loginCode: code,
                       projectId: pid, accountId: aid, name: (ua["name"] as? String) ?? "")
    }

    // MARK: - 余额 / 状态

    static func findValue(_ obj: Any?, _ keys: [String], _ depth: Int = 0) -> Any? {
        guard depth <= 4, let dict = obj as? [String: Any] else { return nil }
        for k in keys {
            if let v = dict[k], !(v is NSNull) { return v }
        }
        for (_, v) in dict {
            if let r = findValue(v, keys, depth + 1) { return r }
        }
        return nil
    }

    static func parseBalance(_ j: [String: Any]) -> String {
        let data = j["data"]
        if let v = findValue(data, ["accountRealMoneyStr", "accountMoneyStr", "balanceMoneyStr", "realMoneyStr"]),
           let n = Double("\(v)"), n.isFinite {
            return String(format: "%.2f", n)
        }
        if let v = findValue(data, ["accountRealMoney", "accountMoney"]),
           let n = Double("\(v)"), n.isFinite {
            return String(format: "%.2f", n / 1000.0)
        }
        if let v = findValue(data, ["money", "balance"]),
           let n = Double("\(v)"), n.isFinite {
            return String(format: "%.2f", n)
        }
        return "?"
    }

    /// 一卡通余额 + 微信免密代扣签约状态。未签约（signStatus=0）时服务端不给 amount。
    static func campusInfo(_ s: Session) async -> (amount: String?, signStatus: Int?)? {
        guard let j = try? await call("GET", "/settlement/campus/userInfo", params: authParams(s)),
              (j["success"] as? Bool) == true,
              let d = j["data"] as? [String: Any] else { return nil }
        return (strVal(d["amount"]), intVal(d["signStatus"]))
    }

    static func snapshot(_ s: Session, sn: String) async throws -> Snapshot {
        var snap = Snapshot(balance: "?", using: false, usingText: "", orderNo: nil, signed: nil)

        // 首选一卡通真实余额（含签约状态）；失败再退回钱包余额
        if let ci = await campusInfo(s) {
            snap.signed = ci.signStatus == 1
            if let a = ci.amount, let n = Double(a), n.isFinite {
                snap.balance = String(format: "%.2f", n)
            }
        }
        if snap.balance == "?" {
            var w = try await call("GET", "/account/wallet/money", params: authParams(s))
            if (w["success"] as? Bool) != true {
                w = try await call("GET", "/account/wallet", params: authParams(s))
            }
            if intVal(w["errorCode"]) == 8 {
                throw ApiError.session((w["errorMessage"] as? String) ?? "会话失效")
            }
            if (w["success"] as? Bool) == true { snap.balance = parseBalance(w) }
        }

        if sn.isEmpty {
            snap.usingText = "未设置设备码"
            return snap
        }

        let u = try await call("POST", "/order/tcpDevice/query/rateOrder/using",
                               form: authForm(s, ["snCode": sn, "xfModel": "0"]))
        if intVal(u["errorCode"]) == 8 {
            throw ApiError.session((u["errorMessage"] as? String) ?? "会话失效")
        }
        if let d = u["data"] as? [String: Any], let no = strVal(d["orderNo"]), !no.isEmpty {
            let isOwner = (d["isOwner"] as? Bool) ?? true
            snap.using = true
            snap.usingText = isOwner ? "使用中" : "别人正在用"
            snap.orderNo = no
        } else if intVal(u["errorCode"]) == 307 {
            snap.using = true
            snap.usingText = "使用中"
        } else if (u["success"] as? Bool) == true {
            snap.usingText = "空闲"
        }
        return snap
    }

    // MARK: - 开阀

    static func openWater(_ s: Session, sn: String) async throws -> String {
        var extra: [String: String] = ["snCode": sn, "xfModel": "0"]
        var r = try await call("POST", "/order/tcpDevice/downRate/rateOrder", form: authForm(s, extra))
        if intVal(r["errorCode"]) == -2 {
            extra["orderAuthCode"] = ""
            r = try await call("POST", "/order/ali/tcpDevice/downRate/rateOrder", form: authForm(s, extra))
        }
        if intVal(r["errorCode"]) == 8 {
            throw ApiError.session((r["errorMessage"] as? String) ?? "会话失效")
        }
        if intVal(r["errorCode"]) == 307 {
            if let d = r["data"] as? [String: Any], let no = strVal(d["orderNo"]),
               (d["isOwner"] as? Bool) != false, !no.isEmpty {
                return no
            }
            throw ApiError.msg("设备正在使用中")
        }
        try must(r)

        var orderNo = ""
        if let d = r["data"] as? [String: Any], let no = strVal(d["orderNo"]) { orderNo = no }

        for i in 0..<8 {
            try await Task.sleep(nanoseconds: i == 0 ? 1_500_000_000 : 2_000_000_000)
            var extra2: [String: String] = ["snCode": sn]
            if !orderNo.isEmpty { extra2["orderNo"] = orderNo }
            let q = try await call("POST", "/order/tcpDevice/query/downRateResult", form: authForm(s, extra2))
            let qc = intVal(q["errorCode"])
            if qc == 8 { throw ApiError.session((q["errorMessage"] as? String) ?? "会话失效") }
            if qc == 307 { throw ApiError.msg("设备正在使用中（可能别人的单）") }
            if (q["success"] as? Bool) == true, qc == 0,
               let d = q["data"] as? [String: Any], let no = strVal(d["orderNo"]), !no.isEmpty {
                return no
            }
            if qc == 1 { continue }
            if (q["success"] as? Bool) == false {
                throw ApiError.msg((q["errorMessage"] as? String) ?? "开阀失败")
            }
        }
        throw ApiError.msg("开阀结果没确认（可能还在路上）。过几秒看状态，或点「关热水」")
    }

    // MARK: - 关阀 + 结算

    static func closeWater(_ s: Session, sn: String, cachedNo: String?) async throws -> CloseResult {
        var orderNo = cachedNo ?? ""

        let st = try await call("POST", "/order/tcpDevice/query/rateOrder/using",
                                form: authForm(s, ["snCode": sn, "xfModel": "0"]))
        if intVal(st["errorCode"]) == 8 {
            throw ApiError.session((st["errorMessage"] as? String) ?? "会话失效")
        }
        if let d = st["data"] as? [String: Any], let no = strVal(d["orderNo"]), !no.isEmpty {
            if (d["isOwner"] as? Bool) == false {
                throw ApiError.msg("设备上是别人的订单，没法替你关")
            }
            orderNo = no
        }
        if orderNo.isEmpty {
            throw ApiError.msg("没有可关闭的订单（设备可能已经停了）")
        }

        let r = try await call("POST", "/order/tcpDevice/closeOrder",
                               form: authForm(s, ["snCode": sn, "orderNo": orderNo]))
        if intVal(r["errorCode"]) == 8 {
            throw ApiError.session((r["errorMessage"] as? String) ?? "会话失效")
        }
        let rmsg = (r["errorMessage"] as? String) ?? ""
        let alreadyClosing = intVal(r["errorCode"]) == 307 || rmsg.contains("已在") || rmsg.contains("关闭中")
        if !alreadyClosing { try must(r) }

        var closed = false
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds: 800_000_000)
            let q = try await call("POST", "/order/tcpDevice/query/rateOrder/using",
                                   form: authForm(s, ["snCode": sn, "xfModel": "0"]))
            if (q["success"] as? Bool) == true {
                if let d = q["data"] as? [String: Any], let no = strVal(d["orderNo"]), !no.isEmpty {
                    if no != orderNo { closed = true; break }
                } else {
                    closed = true
                    break
                }
            }
        }

        var consume: Int?
        var preAfter: Int?
        if let c = try? await call("POST", "/order/consumeOrder/result/query",
                                   form: authForm(s, ["snCode": sn, "orderNo": orderNo])),
           (c["success"] as? Bool) == true, let d = c["data"] as? [String: Any] {
            consume = intVal(d["consumeMoney"])
            preAfter = intVal(d["preDeductMoneyAfter"])
        }
        return CloseResult(orderNo: orderNo, closed: closed, consumeMoney: consume, preDeductAfter: preAfter)
    }

    // MARK: - 账单

    /// yyyy-MM，monthsAgo=0 本月，1 上个月……
    static func monthString(_ monthsAgo: Int) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM"
        df.locale = Locale(identifier: "en_US_POSIX")
        let d = Calendar.current.date(byAdding: .month, value: -monthsAgo, to: Date()) ?? Date()
        return df.string(from: d)
    }

    static func billItems(_ s: Session, month: String) async throws -> [BillItem] {
        let j = try await call("GET", "/order/query/account/bill/list",
                               params: authForm(s, ["month": month, "billRequestType": "2"]))
        if intVal(j["errorCode"]) == 8 {
            throw ApiError.session((j["errorMessage"] as? String) ?? "会话失效")
        }
        try must(j)

        var arr: [[String: Any]] = []
        if let a = j["data"] as? [[String: Any]] {
            arr = a
        } else if let d = j["data"] as? [String: Any] {
            if let a = d["list"] as? [[String: Any]] { arr = a }
            else if let a = d["records"] as? [[String: Any]] { arr = a }
            else if let a = d["rows"] as? [[String: Any]] { arr = a }
        }
        return arr.map { item in
            let b = (item["consumeBillDTO"] as? [String: Any]) ?? item
            return BillItem(orderId: strVal(b["orderId"]) ?? "",
                            consumeDate: (b["consumeDate"] as? String) ?? "",
                            money: strVal(b["consumeMoney"]) ?? "0",
                            desc: (b["description"] as? String) ?? "")
        }
    }

    /// 账单详情：带 deviceSnCode —— 没贴纸时靠它反查这台水表的设备码
    static func billDetail(_ s: Session, orderId: String, consumeDate: String) async -> (sn: String, desc: String)? {
        guard let j = try? await call("GET", "/order/query/account/bill/detail",
                                      params: authForm(s, ["orderId": orderId, "consumeDate": consumeDate])),
              (j["success"] as? Bool) == true,
              let d = j["data"] as? [String: Any] else { return nil }
        let sn = strVal(d["deviceSnCode"]) ?? strVal(d["deviceSncode"]) ?? strVal(d["snCode"]) ?? ""
        let desc = (d["description"] as? String) ?? ""
        return (sn, desc)
    }
}
