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
    @State private var showSn = false
    @State private var snInput = ""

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
                        snInput = model.snCode
                        showSn = true
                    } label: {
                        Label("修改设备码", systemImage: "qrcode.viewfinder")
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
            .alert("设备码", isPresented: $showSn) {
                TextField("snCode", text: $snInput)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("保存") {
                    model.setSn(snInput.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("水表/热水器二维码上的 snCode（如 QZXY20230001 或 AABBCCDDEEFF）")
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
