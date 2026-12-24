import Foundation

/// 汉拓 HENTRE 直饮水机（饮水 ID / did），和趣智（凯路热水表）完全是两套后端
struct DrinkDevice: Equatable {
    var did: String = ""
    var mac: String = ""
    var name: String = ""
    var firmware: String = ""
    var online: Bool = false
    var rateNormal: Double = 0   // 常温 元/升
    var rateHot: Double = 0      // 热水 元/升
    var rateIce: Double = 0      // 冰水 元/升
    var totalQty: Double = 0     // 累计出水，升
    var lastUse: Date? = nil
    var project: String = ""
}

enum HentreClient {
    static let base = "https://smartmgr.hentre.com"
    /// 页面自带的免登录 token（只够读设备 / 费率，不能下单）
    static let openAuth = "Basic x012345678901234x012345678901234"
    /// 屏幕 15 位「饮水ID」后面补一个 0 才是 did
    static let defaultDid = "8650160529340800"

    private static func num(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// 读设备信息 + 费率（只读，不产生订单）
    static func schema(did: String) async throws -> DrinkDevice {
        let didT = did.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !didT.isEmpty else { throw ApiError.msg("设备号是空的") }
        var comp = URLComponents(string: base + "/kzy/dev/schema")
        comp?.queryItems = [
            URLQueryItem(name: "did", value: didT),
            URLQueryItem(name: "hasRate", value: "true"),
            URLQueryItem(name: "hasAd", value: "false"),
        ]
        guard let url = comp?.url else { throw ApiError.msg("URL 构造失败") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue(openAuth, forHTTPHeaderField: "Authorization")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 AlipayClient/10.5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://smartmgr.hentre.com/antfin/index/index.html?qrid=" + String(didT.prefix(15)), forHTTPHeaderField: "Referer")

        let data: Data
        do {
            let (d, _) = try await URLSession.shared.data(for: req)
            data = d
        } catch {
            throw ApiError.msg("网络异常：\(error.localizedDescription)")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ApiError.msg("返回内容看不懂")
        }
        let code = (obj["code"] as? NSNumber)?.intValue ?? -1
        if code != 0 {
            let m = (obj["msg"] as? String) ?? "接口返回错误（\(code)）"
            throw ApiError.msg(m)
        }
        guard let d = obj["data"] as? [String: Any], let dev = d["dev"] as? [String: Any] else {
            throw ApiError.msg("没查到这台饮水机")
        }

        var r = DrinkDevice()
        r.did = (dev["id"] as? String) ?? didT
        r.mac = (dev["mac"] as? String) ?? ""
        r.name = (dev["name"] as? String) ?? ""
        r.firmware = (dev["fmv"] as? String) ?? ""
        r.online = ((dev["nwkStatus"] as? NSNumber)?.intValue ?? 0) == 1
        if let ts = num(dev["lastUseTime"]), ts > 0 {
            r.lastUse = Date(timeIntervalSince1970: ts / 1000.0)
        }
        if let ext = dev["extStatus"] as? [[String: Any]], let first = ext.first {
            r.totalQty = num(first["qty"]) ?? 0
        }

        if let wr = d["wr"] as? [String: Any], let rates = wr["rates"] as? [Any] {
            if rates.count > 0 { r.rateNormal = num(rates[0]) ?? 0 }
            if rates.count > 1 { r.rateHot = num(rates[1]) ?? 0 }
            if rates.count > 2 { r.rateIce = num(rates[2]) ?? 0 }
        }
        if let ep = d["ep"] as? [String: Any] {
            r.project = (ep["name"] as? String) ?? ""
        }
        return r
    }
}
