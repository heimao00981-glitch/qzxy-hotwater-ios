import SwiftUI

@main
struct QzxyApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.session == nil {
            LoginView()
        } else {
            HomeView()
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var model: AppModel
    @State private var phone = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("趣智热水").font(.largeTitle.bold())
                Text("无广告 · 只做热水开关 / 余额 / 账单\n密码只用于换 loginCode，不保存")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)

                TextField("手机号", text: $phone)
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
                    .textFieldStyle(.roundedBorder)
                SecureField("密码", text: $password)
                    .textFieldStyle(.roundedBorder)

                Button {
                    let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await model.login(phone: p, password: password) }
                } label: {
                    HStack {
                        Spacer()
                        if model.busy { ProgressView().padding(.trailing, 6) }
                        Text("登录")
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || phone.isEmpty || password.isEmpty)

                Spacer()
            }
            .padding(24)
            .alert(model.alertTitle, isPresented: $model.showAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(model.alertText)
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showBind = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("一卡通余额")
                        Spacer()
                        Text("¥\(model.balance)").font(.title3.weight(.bold))
                    }
                    if let signed = model.signed {
                        HStack {
                            Text("扣费方式")
                            Spacer()
                            Text(signed ? "微信免密代扣（已签约）" : "未签约")
                                .foregroundStyle(signed ? Color.green : Color.secondary)
                        }
                    }
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(model.usingText.isEmpty ? "—" : model.usingText)
                            .foregroundStyle(model.using ? Color.orange : Color.secondary)
                    }
                    HStack {
                        Text("设备码")
                        Spacer()
                        Text(model.snCode.isEmpty ? "未设置" : model.snCode).foregroundStyle(.secondary)
                    }
                    if !model.deviceName.isEmpty {
                        HStack {
                            Text("设备名称")
                            Spacer()
                            Text(model.deviceName).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                        }
                    }
                    if let s = model.session, !s.name.isEmpty {
                        HStack {
                            Text("账号")
                            Spacer()
                            Text(s.name).foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await model.openWater() }
                    } label: {
                        Label("开热水", systemImage: "drop.fill")
                    }
                    Button {
                        Task { await model.closeWater() }
                    } label: {
                        Label("关热水（结算）", systemImage: "stop.circle.fill")
                    }
                }

                Section {
                    Button {
                        Task { await model.loadBills() }
                    } label: {
                        Label("本月账单", systemImage: "doc.text")
                    }
                    Button {
                        showBind = true
                    } label: {
                        Label("绑定 / 修改设备", systemImage: "qrcode.viewfinder")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        model.logout()
                    } label: {
                        Text("退出登录")
                    }
                }
            }
            .navigationTitle("趣智热水")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await model.refresh() }
            .task { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if model.busy { ProgressView() }
                }
            }
            .alert(model.alertTitle, isPresented: $model.showAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(model.alertText)
            }
            .sheet(isPresented: $showBind) {
                BindSheet().environmentObject(model)
            }
            .sheet(isPresented: $model.showBills) {
                NavigationStack {
                    List {
                        ForEach(Array(model.bills.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.footnote)
                        }
                    }
                    .navigationTitle("本月账单")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("关闭") { model.showBills = false }
                        }
                    }
                }
            }
        }
    }
}
struct BindSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("12 位设备号，如 159084186513", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                    Button {
                        scanning = true
                    } label: {
                        Label("扫水表上的二维码", systemImage: "qrcode.viewfinder")
                    }
                } footer: {
                    Text("扫的是水表上「扫码用水」那张贴纸，内容长这样：KLCXKJ-Water,G,159084186513，最后那串 12 位数字就是设备码。机器铭牌上的小二维码（厂家出厂信息）和「扫码下载 App」都不是。")
                }
                Section {
                    Button {
                        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                        Task { await model.bindSn(c) }
                    } label: {
                        Text("保存并查询设备")
                    }
                    .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section {
                    Button {
                        Task { await model.discoverSnFromBills() }
                    } label: {
                        HStack {
                            Label("找不到贴纸？从账单里反查设备码", systemImage: "clock.arrow.circlepath")
                            if model.busy {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(model.busy)
                } footer: {
                    Text("翻最近几个月的账单，逐条查详情里的 deviceSnCode。只读，不产生任何订单。")
                }
                if !model.snCandidates.isEmpty {
                    Section("账单里的设备（点一下绑定）") {
                        ForEach(model.snCandidates) { c in
                            Button {
                                dismiss()
                                Task { await model.bindSn(c.sn) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.sn).font(.body.monospacedDigit())
                                    if !c.desc.isEmpty {
                                        Text(c.desc).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("绑定设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear { code = model.snCode }
            .fullScreenCover(isPresented: $scanning) {
                ScannerScreen { raw in
                    dismiss()
                    Task { await model.applyScan(raw) }
                }
            }
        }
    }
}
