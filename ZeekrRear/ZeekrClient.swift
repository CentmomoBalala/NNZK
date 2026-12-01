import Foundation

/// 极氪短信通道客户端（由 Android ZeekrClient.java 逐条转译）
/// GW1 = api-gw-toc.zeekrlife.com（短信+登录） GW2 = api.zeekrline.com（token/车况） GW3 = snc-tsp（控车/共享车）
final class ZeekrClient {

    // ---- 官方 App 烘焙密钥（与 Android 一致）----
    static let CA_SECRET = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCz09z6e9WOcNq+nUMX8Vq1Xe2EmJxuR3XbtureDCS90dfkok"
    static let LINE_SECRET = "e83a60805fa54de9bdfcb0f2d6bca757"
    static let AES_KEY = "a01a6db985a2f5d4"
    static let AES_IV = "ed446b8b8845013d"
    static let GW1_HOST = "https://api-gw-toc.zeekrlife.com"
    static let GW2_BASE = "https://api.zeekrline.com"
    static let GW3_BASE = "https://snc-tsp-api.zeekrlife.com"
    static let APP_VERSION = "5.0.5"
    static let DEVICE_MODEL = "Android SDK built for arm64"
    static let DEVICE_SDK = "26"
    static let DEVICE_BRAND = "Android"
    static let DEVICE_OS_RELEASE = "8.0.0"
    static let LOGIN_DEVICE_ID = "\(DEVICE_BRAND)-\(DEVICE_MODEL)-\(DEVICE_SDK)-\(DEVICE_OS_RELEASE)"
    static let SNC_SECRET = "890efe3207af95348b95f66b2ee7da04"
    static let GW3_APP_ID = "ZEEKRCNCH001M0001"
    static let GW3_APPID_HEADER = "ONEX97FB91F061405"
    static let TIMEOUT = 20000
    static let DEFAULT_AMAP_KEY = "f95cb1c860ecfebf76068030b11557d4"

    private let prefs = UserDefaults.standard

    private var deviceId: String
    private var jwt: String?
    private var accessToken: String?
    private var refreshToken: String?
    private var userId: String?
    private var clientId: String?
    private(set) var vin: String?
    private var gw3Token: String?
    private var lastGw3Error: String?
    private var lastRawJson: String?
    private var lastKeysDump: String?
    private var lastSource: String?

    init() {
        deviceId = prefs.string(forKey: "device_id") ?? ""
        if deviceId.isEmpty {
            deviceId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            prefs.set(deviceId, forKey: "device_id")
        }
        jwt = prefs.string(forKey: "jwt")
        accessToken = prefs.string(forKey: "access_token")
        refreshToken = prefs.string(forKey: "refresh_token")
        userId = prefs.string(forKey: "user_id")
        clientId = prefs.string(forKey: "client_id")
        vin = prefs.string(forKey: "vin")
    }

    func loggedIn() -> Bool { accessToken != nil && vin != nil }

    // =================== 签名头 ===================

    private static func ts() -> String { String(Int64(Date().timeIntervalSince1970 * 1000)) }
    private static func nonce() -> Int64 { Int64.random(in: 0..<100000000) }

    private func gw1Headers() -> [String: String] {
        let t = Self.ts(); let n = Self.nonce()
        return [
            "User-Agent": "okhttp/4.12.0",
            "request-original": "zeekr-app",
            "Accept-Language": "zh-Hans-CN;q=1, en-CN;q=0.9",
            "Content-Type": "application/json; charset=UTF-8",
            "app_code": "toc_android_zeekrapp",
            "app_type": "android",
            "app_version": Self.APP_VERSION,
            "platform": "ANDROID",
            "phone_model": Self.DEVICE_MODEL,
            "phone_version": Self.DEVICE_SDK,
            "workspaceId": "prod",
            "x_gray_code": "",
            "x_ca_secret": Self.CA_SECRET,
            "x_ca_key": "APP-SIGN-SECRET-KEY",
            "x_ca_timestamp": t,
            "x_ca_nonce": String(n),
            "x_ca_sign": Crypto.signGw1(t, n, Self.CA_SECRET),
            "device_id": deviceId,
            "Authorization": jwt ?? ""
        ]
    }

    private func gw2Headers(_ method: String, _ path: String,
                            _ params: [String: String]?, _ body: String?) -> [String: String] {
        let t = Self.ts()
        let n = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        return [
            "content-type": "application/json",
            "x-api-signature-version": "1.0",
            "x-app-id": "ZEEKRAPP",
            "user-agent": "ZeekrLife/4.0.2 (iPhone; iOS 17.4.1; Scale/3.00)",
            "x-device-model": "iPhone",
            "x-device-manufacture": "Apple",
            "x-agent-type": "iOS",
            "x-device-type": "mobile",
            "platform": "NON-CMA",
            "x-env-type": "production",
            "accept-language": "zh-Hans-CN;q=1, en-CN;q=0.9",
            "x-agent-version": "17.4.1",
            "accept": "application/json;responseformat=3",
            "x-device-brand": "Apple",
            "x-operator-code": "ZEEKR",
            "x-device-identifier": deviceId,
            "authorization": accessToken ?? "",
            "x-client-id": clientId ?? "",
            "x-timestamp": t,
            "x-api-signature-nonce": n,
            "x-signature": Crypto.signGw2(method, path, params, body, t, n, Self.LINE_SECRET)
        ]
    }

    // =================== HTTP 封装 ===================

    private static func withQuery(_ base: String, _ params: [String: String]?) -> String {
        guard let params = params, !params.isEmpty else { return base }
        var sb = base
        var first = !base.contains("?")
        for (k, v) in params {
            sb += (first ? "?" : "&")
            first = false
            let ek = k.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
            sb += ek + "=" + ev
        }
        return sb
    }

    private func gw1(_ method: String, _ path: String,
                     _ params: [String: String]?, _ body: String?) throws -> [String: Any] {
        let url = Self.withQuery(Self.GW1_HOST + path, params)
        let resp = try Http.request(method, url, gw1Headers(), body, Self.TIMEOUT)
        return try Self.parse(resp)
    }

    private func gw2(_ method: String, _ path: String,
                     _ params: [String: String]?, _ body: String?) throws -> [String: Any] {
        let url = Self.withQuery(Self.GW2_BASE + path, params)
        let resp = try Http.request(method, url, gw2Headers(method, path, params, body), body, Self.TIMEOUT)
        let o = try Self.parse(resp)
        let code = Self.codeOf(o)
        if code != "000000" && code != "1000" {
            let msg = (o["msg"] as? String) ?? (o["message"] as? String) ?? ""
            throw NSError(domain: "gw2", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "GW2 \(code.isEmpty ? "无code" : code) \(msg) | \(method) \(path) | \(Self.snippet(resp))"])
        }
        return o
    }

    /// code 可能是字符串 "000000"，也可能是数字 1000 —— 都要认
    static func codeOf(_ o: [String: Any]) -> String {
        if let s = o["code"] as? String { return s }
        if let n = o["code"] as? NSNumber { return n.stringValue }
        return ""
    }

    /// 错误里带一小段原始响应，便于下次一眼定位
    static func snippet(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "\n", with: " ")
        return t.count > 160 ? String(t.prefix(160)) + "…" : t
    }

    // =================== GW3 ===================

    private static func bearer(_ token: String?) -> String {
        guard let t = token, !t.isEmpty else { return "" }
        return t.lowercased().hasPrefix("bearer ") ? t : "Bearer " + t
    }

    private func gw3Headers(_ method: String, _ path: String, _ p: [String: String]?,
                            _ body: String?, _ vinHeader: String?, _ token: String?) -> [String: String] {
        let t = Self.ts()
        let n = UUID().uuidString
        var h: [String: String] = [
            "X-APP-ID": Self.GW3_APP_ID,
            "AppId": Self.GW3_APPID_HEADER,
            "X-TIMESTAMP": t,
            "X-API-SIGNATURE-VERSION": "2.0",
            "Accept-Language": "en-US",
            "Content-Type": "application/json; charset=UTF-8",
            "X-PROJECT-ID": "ZEEKR",
            "X-P": "Android",
            "X-DEVICE-ID": deviceId,
            "X-APP-OS-VERSION": Self.APP_VERSION,
            "X-PLATFORM": "APP",
            "X-API-SIGNATURE-NONCE": n,
            "User-Agent": "okhttp/4.12.0"
        ]
        if let v = vinHeader, !v.isEmpty { h["X-VIN"] = v }
        if let t = token, !t.isEmpty { h["Authorization"] = Self.bearer(t) }
        h["X-SIGNATURE"] = Crypto.signGw3(method, path, h, p, body, Self.SNC_SECRET)
        return h
    }

    private func gw3(_ method: String, _ path: String, _ p: [String: String]?,
                     _ body: String?, _ vinForHeader: String?, _ token: String?) throws -> [String: Any] {
        let url = Self.withQuery(Self.GW3_BASE + path, p)
        let vinHeader = vinForHeader.map { Crypto.encryptVin($0, Self.AES_KEY, Self.AES_IV) }
        let resp = try Http.request(method, url, gw3Headers(method, path, p, body, vinHeader, token),
                                    body, Self.TIMEOUT)
        return try Self.parse(resp)
    }

    /// 用 GW1 的 JWT 换 GW3 访问令牌；失败只记录不阻断
    private func sncLogin() {
        do {
            let b: [String: Any] = [
                "credential": "", "identifier": "", "identityType": 5,
                "loginDeviceId": Self.LOGIN_DEVICE_ID, "loginDeviceJgId": "",
                "loginDeviceType": 1, "loginPhoneBrand": "Android",
                "loginPhoneModel": Self.DEVICE_MODEL, "loginSystem": "Android",
                "token": Self.bearer(jwt)
            ]
            let r = try gw3("POST", "/ms-user-auth/v1.0/auth/login", nil,
                            Self.json(b), nil, nil)
            let code = Self.codeOf(r)
            guard code == "000000" else {
                lastGw3Error = "GW3 登录被拒 \(code) \(r["msg"] ?? "")"; return
            }
            guard let d = r["data"] as? [String: Any],
                  let token = d["accessToken"] as? String, !token.isEmpty else {
                lastGw3Error = "GW3 登录无 accessToken"; return
            }
            gw3Token = token
            lastGw3Error = nil
        } catch {
            lastGw3Error = "GW3 登录异常: \(error.localizedDescription)"
        }
    }

    private func gw3FirstVin() throws -> String? {
        let r = try gw3("GET", "/ms-app-bff/api/v3.0/veh/vehicle-list",
                        ["needSharedCar": "true"], nil, nil, gw3Token ?? jwt)
        let code = Self.codeOf(r)
        guard code == "000000" else {
            throw NSError(domain: "gw3", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "GW3 列表 \(code) \(r["msg"] ?? "")"])
        }
        var list: [Any]?
        if let arr = r["data"] as? [Any] {
            list = arr
        } else if let d = r["data"] as? [String: Any] {
            list = d["list"] as? [Any] ?? d["vehicles"] as? [Any]
        }
        guard let l = list, let first = l.first else { return nil }
        if let s = first as? String { return s }
        guard let v = first as? [String: Any] else { return nil }
        var found = v["vin"] as? String
        if (found ?? "").isEmpty, let base = v["vehicleBaseInfo"] as? [String: Any] {
            found = base["vin"] as? String
        }
        return found
    }

    private func gw3Status(_ v: String) throws -> [String: Any] {
        let r = try gw3("GET", "/ms-vehicle-status/api/v1.0/vehicle/status/latest",
                        ["latest": "", "target": "new"], nil, v, gw3Token)
        let code = Self.codeOf(r)
        guard code == "000000" else {
            throw NSError(domain: "gw3", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "GW3 车况 \(code) \(r["msg"] ?? "")"])
        }
        return r["data"] as? [String: Any] ?? [:]
    }

    // =================== 登录 ===================

    func sendSms(_ phone: String, _ region: String) throws -> [String: Any] {
        let p = ["mobile": phone, "x_ca_time": Self.ts(), "regionCode": region]
        let o = try gw1("GET", "/zeekrlife-app-user/v1/user/pub/sms/authCode", p, nil)
        let code = Self.codeOf(o)
        guard code == "000000" else {
            throw NSError(domain: "sms", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(o["msg"] ?? "发送失败：\(code)")"])
        }
        return o
    }

    func login(_ phone: String, _ smsCode: String, _ region: String) throws {
        let body: [String: Any] = [
            "mobile": phone, "deviceId": deviceId, "smsCode": smsCode,
            "channel": 2, "x_ca_time": Self.ts(), "deviceName": Self.DEVICE_MODEL,
            "skipSmsCode": "0", "regionCode": region, "ip": "192.168.1.1"
        ]
        let login = try gw1("POST", "/zeekrlife-app-user/v1/user/pub/login/mobile", nil, Self.json(body))
        guard Self.codeOf(login) == "000000" else {
            throw NSError(domain: "login", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(login["msg"] ?? "验证码校验失败")"])
        }
        guard let data = login["data"] as? [String: Any],
              let newJwt = data["jwtToken"] as? String, !newJwt.isEmpty else {
            throw NSError(domain: "login", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "登录未返回 JWT"])
        }
        jwt = newJwt

        let access = try gw1("GET", "/zeekrlife-mp-auth2/v1/auth/accessCodeList",
                             ["envType": "3"], nil)
        guard let aData = access["data"] as? [String: Any],
              let yikat = aData["YIKAT_NEW"] as? String, !yikat.isEmpty else {
            throw NSError(domain: "login", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "未取到 accessCode(YIKAT_NEW)"])
        }
        let ecar = try gw2("POST", "/auth/account/session/secure",
                           ["identity_type": "zeekr"], Self.json(["authCode": yikat]))
        guard let eData = ecar["data"] as? [String: Any],
              let at = eData["accessToken"] as? String, !at.isEmpty else {
            throw NSError(domain: "login", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "GW2 登录失败：未返回 accessToken"])
        }
        accessToken = at
        userId = (eData["userId"] as? String) ?? userId
        clientId = (eData["clientId"] as? String) ?? clientId
        refreshToken = (eData["refreshToken"] as? String) ?? refreshToken

        sncLogin()
        vin = loadVehicleList()
        if vin == nil || vin!.isEmpty {
            throw NSError(domain: "login", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "该账号下没有可用车辆" + (lastGw3Error.map { "（\($0)）" } ?? "")])
        }
        prefs.set(jwt, forKey: "jwt")
        prefs.set(accessToken, forKey: "access_token")
        prefs.set(refreshToken, forKey: "refresh_token")
        prefs.set(userId, forKey: "user_id")
        prefs.set(clientId, forKey: "client_id")
        prefs.set(vin, forKey: "vin")
    }

    private func loadVehicleList() -> String? {
        if let v = try? gw3FirstVin(), !v.isEmpty { return v }
        return try? gw2FirstVin()
    }

    private func gw2FirstVin() throws -> String? {
        let o = try gw2("GET", "/device-platform/user/vehicle/secure",
                        ["id": userId ?? "", "needSharedCar": "1"], nil)
        guard let data = o["data"] as? [String: Any],
              let list = data["list"] as? [Any], let first = list.first else { return nil }
        if let s = first as? String { return s }
        guard let v = first as? [String: Any] else { return nil }
        var found = v["vin"] as? String
        if (found ?? "").isEmpty, let basic = v["vehicleBaseInfo"] as? [String: Any] {
            found = basic["vin"] as? String
        }
        return found
    }

    // =================== 车况 ===================

    func fetchStatusSelfHeal() throws -> [String: Any] {
        do { return try fetchStatus() }
        catch {
            sncLogin()
            return try fetchStatus()
        }
    }

    func fetchStatus() throws -> [String: Any] {
        guard loggedIn() else {
            throw NSError(domain: "fetch", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "未登录"])
        }
        if gw3Token == nil && jwt != nil { sncLogin() }

        var raw: [String: Any]?
        var err: String?
        if gw3Token != nil {
            do {
                raw = try gw3Status(vin!)
                lastSource = "gw3"
            } catch { err = error.localizedDescription }
        }
        if raw == nil {
            do {
                let o = try gw2("GET", "/remote-control/vehicle/status/" + vin!,
                    ["latest": "Local", "target": "basic%2Cmore", "userId": userId ?? ""], nil)
                let data = o["data"] as? [String: Any]
                raw = (data?["vehicleStatus"] as? [String: Any]) ?? data
                lastSource = "gw2"
            } catch {
                throw NSError(domain: "fetch", code: 2, userInfo: [NSLocalizedDescriptionKey:
                    (err.map { "\($0) / " } ?? "") + error.localizedDescription])
            }
        }
        guard let r = raw else {
            throw NSError(domain: "fetch", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "车况返回为空" + (err.map { "（\($0)）" } ?? "")])
        }
        lastRawJson = Self.json(r)
        var out = map(r)
        maybeGeocode(&out)
        return out
    }

    // ---- 字段别名（与 Android 一致）----
    static let A_SOC = ["electricVehicleStatus.chargeLevel", "batteryLevel",
        "powerBatteryLevel", "batterySoc", "evSoc", "soc", "remainingBatteryPercentage"]
    static let A_RANGE = ["distanceToEmptyOnBatteryOnly", "remainKm",
        "remainingRange", "evRange", "electricRange", "range", "distanceToEmpty"]
    static let A_CHARGE_STATE = ["chargeSts", "chargeStatus", "chargerState",
        "chargingStatus", "chargeState", "chargingState", "bmsChargingStatus"]
    static let A_POWER = ["chargePower", "chargingPower", "chargePowerKw",
        "chargingPowerKw", "dcChargePower", "acChargePower", "chargePowers"]
    static let A_VOLT = ["chargeUAct", "chargeVoltage", "bmsChargeVoltage", "chargingVoltage"]
    static let A_CURR = ["chargeIAct", "chargeCurrent", "bmsChargeCurrent", "chargingCurrent"]
    static let A_SPEED = ["chargeSpeed", "chargingSpeed", "chargeRate",
        "chargingRate", "chargeRateC", "chargingRateC"]
    static let A_REMAIN = ["timeToFullyCharged", "remainingChargeTime",
        "remainingChargingTime", "leftChargeTime"]
    static let A_LIMIT = ["chargingLimit.soc", "chargingLimitSoc",
        "chargeLimitSoc", "chargeLimit", "chargingLimit", "socLimit", "targetSoc",
        "maxSoc", "chargeLimitValue"]
    static let A_ODO = ["maintenanceStatus.odometer", "totalOdometer",
        "odometer", "totalMileage", "totalDistance", "vehicleMileage"]
    static let A_TRUNK = ["trunkOpenStatus", "trunkStatus", "trunkDoorStatus", "tailGateStatus"]
    static let A_HOOD = ["engineHoodOpenStatus", "hoodStatus", "hoodOpenStatus",
        "frontHoodStatus", "bonnetStatus"]
    static let A_SENTRY = ["vstdModeState", "sentryMode", "sentryModeState",
        "sentryModeStatus", "campVstdModeStatus", "guardModeStatus", "surveillanceModeStatus"]
    static let A_PARK = ["electricParkBrakeStatus", "parkBrakeStatus",
        "epbStatus", "parkingBrakeStatus"]
    static let A_LOCK = ["centralLockingStatus", "centralLockStatus",
        "vehicleLockStatus", "lockStatus"]
    static let A_LAT = ["basicVehicleStatus.position.latitude",
        "position.latitude", "latitude", "lat", "gpsLatitude"]
    static let A_LON = ["basicVehicleStatus.position.longitude",
        "position.longitude", "longitude", "lon", "lng", "gpsLongitude"]
    static let A_REPORT = ["updateTime", "statusTime", "vehicleStatusTime",
        "statusUpdateTime", "reportTime"]
    static let A_OUT_TEMP = ["exteriorTemp", "outsideTemp", "ambientTemp", "externalTemp"]
    static let A_INSIDE_TEMP = ["climatestatus.interiorTemp", "interiorTemp",
        "insideTemp", "cabinTemp", "temperatureInside", "carInsideTemp"]
    static let A_CONS = ["averPowerConsumption", "averagePowerConsumption",
        "powerConsumption", "avgPowerConsumption"]
    static let A_AC_STATE = ["airConditionStatus", "acStatus", "acSwitchStatus",
        "climatestatus.acSwitch", "climatestatus.acStatus", "climateAcSwitch",
        "hvacSwitchStatus", "acSwitch", "airCondStatus"]
    static let A_CABLE = ["chargeGunStatus", "chargingCableStatus", "cableStatus",
        "chargerConnectStatus", "plugStatus", "gunStatus", "chargePlugStatus"]
    static let A_CLID = ["chargeLidStatus", "backChargeLidStatus",
        "chargePortLidStatus", "chargingLidStatus", "chargeLid", "backChargeLid"]
    static let A_DOOR = ["doorOpenStatus", "doorStatus", "doorOpen", "doorOpenedStatus"]
    static let A_WIN = ["winStatus", "windowStatus", "winOpenStatus", "windowOpenStatus"]
    static let A_WIN_POS = ["winPos", "windowPosition", "winPosition", "windowOpenPercent"]
    static let A_TYRE_P = ["tyreStatus", "tireStatus", "tyrePressure", "tyrePress",
        "tirePressure", "tyrePres"]
    static let A_TYRE_T = ["tyreTemp", "tyreTemperature", "tireTemp", "tireTemperature"]

    static let P_FL = ["driver", "frontleft", "leftfront", "fl"]
    static let P_FR = ["passenger", "frontright", "rightfront", "fr"]
    static let P_RL = ["driverrear", "rearleft", "leftrear", "rl"]
    static let P_RR = ["passengerrear", "rearright", "rightrear", "rr"]

    static func pressure(_ v: Any?) -> Double? {
        guard let d = Flatten.asDouble(v) else { return nil }
        return d > 10 ? d / 100.0 : d   // kPa → bar
    }


    /// nil → NSNull（统一 JSON 空值）
    private func nn(_ v: Any?) -> Any { v ?? NSNull() }
    func map(_ raw: [String: Any]) -> [String: Any] {
        let f = Flatten(raw)
        lastKeysDump = f.dumpPaths()

        var battery: [String: Any] = [:]
        let soc = Flatten.asInt(f.pick(Self.A_SOC))
        let range = Flatten.asDouble(f.pick(Self.A_RANGE))
        let odo = Flatten.asDouble(f.pick(Self.A_ODO))

        var powerRaw = f.pick(Self.A_POWER)
        if powerRaw == nil { powerRaw = f.fuzzy(["charg"], ["power"], ["consumption"], 0.5, 500) }
        var voltRaw = f.pick(Self.A_VOLT)
        if voltRaw == nil { voltRaw = f.fuzzy(["charg"], ["volt"], [], 50, 1000) }
        var currRaw = f.pick(Self.A_CURR)
        if currRaw == nil { currRaw = f.fuzzy(["charg"], ["curr", "ampere"], [], 0.3, 1000) }
        var speedRaw = f.pick(Self.A_SPEED)
        if speedRaw == nil { speedRaw = f.fuzzy(["charg"], ["rate", "speed"], [], 0.05, 20) }
        var limitRaw = f.pick(Self.A_LIMIT)
        if limitRaw == nil { limitRaw = f.fuzzy([], ["limit"], ["time"], 1, 100) }
        var sentryRaw = f.pick(Self.A_SENTRY)
        if sentryRaw == nil { sentryRaw = f.fuzzy([], ["sentry", "vstd"], [], 0, 1) }

        // 电压×电流 回算功率（kW）
        if powerRaw == nil, let v = Flatten.asDouble(voltRaw), let a = Flatten.asDouble(currRaw), abs(v * a) > 0 {
            powerRaw = abs(v * a) / 1000.0
        }

        let currentV = Flatten.asDouble(currRaw)
        let powerV = Flatten.asDouble(powerRaw)
        // 充电判定：电流优先、其次功率；都拿不到按未充电
        let charging: Bool
        if let c = currentV {
            charging = abs(c) > 0.5
        } else if let p = powerV {
            charging = abs(p) > 0.3
        } else {
            charging = false
        }

        battery["percent"] = nn(soc)
        battery["range"] = nn(range.map { String(format: "%.0f km", $0) })
        battery["mileage"] = nn(odo.map { String(format: "%,.0f", $0) })
        battery["charging"] = charging
        battery["charge_state"] = charging ? "充电中" : "未充电"
        putNum(&battery, "power", Flatten.asDouble(powerRaw), 1)
        putNum(&battery, "voltage", Flatten.asDouble(voltRaw), 1)
        putNum(&battery, "current", Flatten.asDouble(currRaw), 1)
        putNum(&battery, "charge_speed", Flatten.asDouble(speedRaw), 1)
        putNum(&battery, "remaining_minutes", Flatten.asDouble(f.pick(Self.A_REMAIN)), 0)
        putNum(&battery, "limit", Flatten.asDouble(limitRaw), 0)

        var tpms: [String: Any] = [:]
        tpms["fl"] = tyre(f, Self.P_FL)
        tpms["fr"] = tyre(f, Self.P_FR)
        tpms["rl"] = tyre(f, Self.P_RL)
        tpms["rr"] = tyre(f, Self.P_RR)

        var body: [String: Any] = [:]
        let locked = Flatten.asBool(f.pick(Self.A_LOCK))
        body["door"] = locked == nil ? "已上锁" : (locked! ? "已上锁" : "未上锁")
        body["window"] = "已关闭"

        var anyDoor = false, anyWin = false
        let posKeys = [("fl", "door_fl", "win_fl"), ("fr", "door_fr", "win_fr"),
                       ("rl", "door_rl", "win_rl"), ("rr", "door_rr", "win_rr")]
        let posAlias = [Self.P_FL, Self.P_FR, Self.P_RL, Self.P_RR]
        for (i, key) in posKeys.enumerated() {
            let dOpen = Flatten.asBool(f.perPosition(Self.A_DOOR, posAlias[i]))
            body[key.1] = nn(dOpen.map { $0 ? "开" : "关" })
            if dOpen == true { anyDoor = true }

            let wRaw = f.perPosition(Self.A_WIN, posAlias[i])
            let wPos = Flatten.asInt(f.perPosition(Self.A_WIN_POS, posAlias[i]))
            let wOpen = Self.winOpen(wRaw, wPos)
            body[key.2] = nn(wOpen.map { $0 ? "开" : "关" })
            body[key.2 + "_pos"] = nn(wPos)
            if wOpen == true { anyWin = true }
        }
        if anyDoor { body["door"] = "未上锁" }
        if anyWin { body["window"] = "未关闭" }

        let trunk = Flatten.asBool(f.pick(Self.A_TRUNK))
        body["trunk"] = nn(trunk.map { $0 ? "已开启" : "已关闭" })
        let hood = Flatten.asBool(f.pick(Self.A_HOOD))
        body["hood"] = nn(hood.map { $0 ? "已开启" : "已关闭" })
        let sentry = Flatten.asBool(sentryRaw)
        body["sentry"] = nn(sentry.map { $0 ? "开启" : "关闭" })
        let park = Flatten.asBool(f.pick(Self.A_PARK))
        body["park_brake"] = nn(park.map { $0 ? "拉起" : "释放" })
        let acOn = Flatten.asBool(f.pick(Self.A_AC_STATE))
        body["ac"] = nn(acOn.map { $0 ? "开" : "关" })
        let cable = Flatten.asBool(f.pick(Self.A_CABLE))
        body["cable"] = nn(cable.map { $0 ? "已连接" : "未连接" })
        let lid = Flatten.asBool(f.pick(Self.A_CLID))
        body["charge_lid"] = nn(lid.map { $0 ? "开" : "关" })

        var info: [String: Any] = [:]
        var lat = Flatten.asDouble(f.pick(Self.A_LAT))
        var lon = Flatten.asDouble(f.pick(Self.A_LON))
        if let la = lat, let lo = lon, abs(la) > 90 {
            let dl = abs(la) > 1e6 ? (abs(la) > 1e7 ? 1e7 : 1e6) : 3600000.0
            lat = la / dl; lon = lo / dl
        }
        info["location"] = nn((lat != nil && lon != nil) ? String(format: "%.4f, %.4f", lat!, lon!) : nil)
        info["report"] = Self.relTime(f.pick(Self.A_REPORT))
        info["update_clock"] = Self.clock(f.pick(Self.A_REPORT))
        let outTemp = Flatten.asDouble(f.pick(Self.A_OUT_TEMP))
        info["outside_temp"] = nn(outTemp.map { String(format: "%.0f °C", $0) })
        let inTemp = Flatten.asDouble(f.pick(Self.A_INSIDE_TEMP))
        info["inside_temp"] = nn(inTemp.map { String(format: "%.0f °C", $0) })
        let cons = Flatten.asDouble(f.pick(Self.A_CONS))
        info["avg_consumption"] = nn(cons.map { round($0 * 10) / 10.0 })

        var out: [String: Any] = [:]
        out["source"] = "live"
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"; fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        out["updated"] = fmt.string(from: Date()) + " 实时"
        out["battery"] = battery
        out["tpms"] = tpms
        out["body"] = body

        if let rawS = lastRawJson, rawS.count > 2,
           let rj = try? Self.parse(rawS), let bv = rj["basicVehicleStatus"] as? [String: Any] {
            var sp = Double(String(describing: bv["speed"] ?? "0")) ?? 0
            var epb = bv["electricParkBrakeStatus"]
            if let ds2 = rj["additionalVehicleStatus"] as? [String: Any],
               let ds3 = ds2["drivingSafetyStatus"] as? [String: Any] {
                epb = ds3["electricParkBrakeStatus"] ?? epb
            }
            let engine = String(describing: bv["engineStatus"] ?? "")
            // 驻车主判据 = EPB：拉起=驻车(车速强制0)，释放=行驶
            let epbS = String(describing: epb ?? "")
            let parked: Bool
            if epbS == "0" || epbS == "1" {
                parked = epbS == "1"
            } else {
                parked = engine == "engine-off" || sp <= 0.5
            }
            if parked { sp = 0 }
            info["speed"] = sp
            info["driving"] = parked ? "驻车" : "行驶"
        }
        out["sentinel"] = ["on": sentry == true]
        out["info"] = info
        return out
    }

    /// 车窗判定：1=开 2=关 0=关；位置>0 视为开
    static func winOpen(_ status: Any?, _ pos: Int?) -> Bool? {
        if let p = pos, p > 0 { return true }
        if let s = Flatten.asDouble(status) {
            let v = Int(s.rounded())
            if v == 1 { return true }
            if v == 0 || v == 2 { return false }
            return Flatten.asBool(status)
        }
        return Flatten.asBool(status)
    }

    private func tyre(_ f: Flatten, _ pos: [String]) -> [String: Any] {
        let p = Self.pressure(f.perPosition(Self.A_TYRE_P, pos))
        let t = Flatten.asInt(f.perPosition(Self.A_TYRE_T, pos))
        return ["pressure": nn(p), "temp": nn(t)]
    }

    private func putNum(_ o: inout [String: Any], _ key: String, _ v: Double?, _ decimals: Int) {
        if let v = v {
            o[key] = Double(String(format: "%.\(decimals)f", v)) ?? v
        } else {
            o[key] = NSNull()
        }
    }

    static func relTime(_ v: Any?) -> Any {
        guard let ts = Flatten.asDouble(v) else {
            guard let v = v else { return NSNull() }
            let s = String(describing: v)
            return s.isEmpty ? NSNull() : s
        }
        let ms = Int64(ts > 1e11 ? ts : ts * 1000)
        let mins = (Int64(Date().timeIntervalSince1970 * 1000) - ms) / 60000
        if mins < 1 { return "刚刚" }
        if mins < 60 { return "\(mins) 分钟前" }
        if mins < 1440 { return "\(mins / 60) 小时前" }
        return "\(mins / 1440) 天前"
    }

    static func clock(_ v: Any?) -> Any {
        guard let ts = Flatten.asDouble(v) else { return NSNull() }
        let ms = ts > 1e11 ? ts : ts * 1000
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"; fmt.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return fmt.string(from: Date(timeIntervalSince1970: ms))
    }

    // ---- 逆地理（高德）----
    private var lastPlace: String?
    private var lastGeoAt: Int64 = 0
    private var lastLat = 0.0, lastLon = 0.0

    private func maybeGeocode(_ out: inout [String: Any]) {
        guard var info = out["info"] as? [String: Any] else { return }
        let loc = info["location"] as? String ?? ""
        if loc.isEmpty || loc == "null" { return }
        let key = prefs.string(forKey: "amap_key") ?? Self.DEFAULT_AMAP_KEY
        if key.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let parts = loc.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let moved = abs(lat - lastLat) > 0.01 || abs(lon - lastLon) > 0.01
        let fresh = now - lastGeoAt < 900000   // 15 分钟
        if let p = lastPlace, (!moved || fresh) {
            info["place"] = p; out["info"] = info; return
        }
        let url = "https://restapi.amap.com/v3/geocode/regeo?key=" + key.trimmingCharacters(in: .whitespaces)
            + "&location=" + parts[1] + "," + parts[0] + "&extensions=base&radius=500"
        guard let resp = try? Http.request("GET", url, nil, nil, 8000),
              let o = try? Self.parse(resp), (o["status"] as? String) == "1",
              let re = o["regeocode"] as? [String: Any] else { return }
        let addr = re["formatted_address"]
        guard let place = addr.map({ String(describing: $0) }), !place.isEmpty, place != "[]" else { return }
        lastPlace = place; lastGeoAt = now; lastLat = lat; lastLon = lon
        info["place"] = place
        out["info"] = info
    }

    // =================== 控车 ===================

    /// 多参数指令（ZAF/RSM 等）：paramsJson = [{"key":..,"value":..},...]
    func rawMulti(_ sid: String, _ cmd: String, _ paramsJson: String) -> String {
        do {
            if gw3Token == nil || gw3Token!.isEmpty { sncLogin() }
            let v = try gw3FirstVin() ?? ""
            let body: [String: Any] = [
                "command": cmd, "serviceId": sid,
                "setting": ["serviceParameters": (try? Self.parseArray(paramsJson)) ?? []]
            ]
            let r = try gw3("POST", "/ms-remote-control/api/v1.0/remoteControl/control",
                            nil, Self.json(body), v, gw3Token)
            let code = String(describing: r["code"] ?? "")
            return Self.json([
                "ok": code == "0" || code == "000000",
                "code": code, "msg": r["msg"] ?? "", "req": "\(sid)/\(cmd)"
            ])
        } catch {
            return "{\"ok\":false,\"msg\":\"\(error.localizedDescription.replacingOccurrences(of: "\"", with: "'"))\"}"
        }
    }

    func controlCar(_ action: String) -> String {
        do {
            var base = action, arg = ""
            if let ci = action.firstIndex(of: ":") {
                base = String(action[..<ci]); arg = String(action[action.index(after: ci)...])
            }
            let sid: String, cmd: String, ps: [(String, String)]
            switch base {
            case "unlock":        sid = "RDU"; cmd = "stop";  ps = [("door", "all")]
            case "lock":          sid = "RDL"; cmd = "start"; ps = [("door", "all")]
            case "flash":         sid = "RHL"; cmd = "start"; ps = [("rhl", "light-flash")]
            case "honk":          sid = "RHL"; cmd = "start"; ps = [("rhl", "horn-light-flash")]
            case "trunk_open":    sid = "RDU"; cmd = "start"; ps = [("target", "trunk")]
            case "frunk_open":    sid = "RDU"; cmd = "start"; ps = [("target", "hood")]
            case "sentry_on":     sid = "RSM"; cmd = "start"; ps = [("rsm", "start")]
            case "sentry_off":    sid = "RSM"; cmd = "stop";  ps = [("rsm", "stop")]
            case "climate_on":    sid = "ZAF"; cmd = "start"; let t = arg.isEmpty ? "22" : arg
                                  ps = [("ac", t), ("duration", "15")]
            case "climate_off":   sid = "ZAF"; cmd = "stop";  ps = [("ac", "0")]
            case "fast_cool":     sid = "ZAF"; cmd = "start"; ps = [("ac", "16"), ("duration", "15")]
            case "fast_heat":     sid = "ZAF"; cmd = "start"; ps = [("ac", "30"), ("duration", "15")]
            case "defrost_on":    sid = "ZAF"; cmd = "start"; ps = [("df", "15")]
            case "defrost_off":   sid = "ZAF"; cmd = "stop";  ps = [("df", "0")]
            case "steer_heat_on": sid = "ZAF"; cmd = "start"; ps = [("sh.11", "8")]
            case "steer_heat_off":sid = "ZAF"; cmd = "stop";  ps = [("sh.11", "0")]
            case "seat_heat_on":  sid = "ZAF"; cmd = "start"; ps = [("sw", "15")]
            case "seat_heat_off": sid = "ZAF"; cmd = "stop";  ps = [("sw", "0")]
            case "battery_preheat": sid = "ZAN"; cmd = "start"; ps = [("zan", "start")]
            case "windows_open":  sid = "RWS"; cmd = "start"; ps = [("target", "window")]
            case "windows_close": sid = "RWS"; cmd = "stop";  ps = [("target", "window")]
            case "ventilate":     sid = "RWS"; cmd = "start"; ps = [("target", "ventilate")]
            case "sunshade_open": sid = "RWS"; cmd = "start"; ps = [("target", "sunshade")]
            case "sunshade_close":sid = "RWS"; cmd = "stop";  ps = [("target", "sunshade")]
            case "charge_start":  sid = "RCS"; cmd = "start"; ps = [("target", "charge")]
            case "charge_stop":   sid = "RCS"; cmd = "stop";  ps = [("target", "charge")]
            default: return "{\"ok\":false,\"msg\":\"unknown action\"}"
            }
            return rawMulti(sid, cmd, Self.json(ps.map { ["key": $0.0, "value": $0.1] }))
        }
    }

    func logout() {
        for k in ["jwt", "access_token", "refresh_token", "user_id", "client_id", "vin"] {
            prefs.removeObject(forKey: k)
        }
        jwt = nil; accessToken = nil; refreshToken = nil
        userId = nil; clientId = nil; vin = nil
        deviceId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        prefs.set(deviceId, forKey: "device_id")
    }

    // =================== JSON 工具 ===================

    static func json(_ o: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: []),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    static func parse(_ s: String) throws -> [String: Any] {
        let o = try JSONSerialization.jsonObject(with: Data(s.utf8), options: [])
        return o as? [String: Any] ?? [:]
    }

    static func parseArray(_ s: String) throws -> [Any] {
        let o = try JSONSerialization.jsonObject(with: Data(s.utf8), options: [])
        return o as? [Any] ?? []
    }
}
