import SwiftUI

public struct ConnectServerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = "uusay-001"
    @State private var baseURL = ""
    @State private var token = ""
    @State private var isConnecting = false
    @State private var errorText: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        UUSAYPrismMark(size: 64, accent: store.prefs.accentTheme.color)
                        Text("连接你的主机")
                            .font(.title3.weight(.semibold))
                        Text("地址和口令仅加密保存在这台 iPhone 的钥匙串里，不会上传到任何第三方。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section("服务器信息") {
                    TextField("备注名称（如 uusay-001）", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("https://你的域名/专属路径", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                    SecureField("管理口令", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Button {
                        Task { await connectNow() }
                    } label: {
                        HStack {
                            Spacer()
                            if isConnecting {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("正在验证...")
                            } else {
                                Text("验证并连接")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                        .frame(minHeight: 32)
                    }
                    .disabled(isConnecting || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("连接节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.isConnected {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .interactiveDismissDisabled(!store.isConnected)
        }
    }

    private func connectNow() async {
        isConnecting = true
        errorText = nil
        defer { isConnecting = false }
        do {
            try await store.connect(name: name, baseURL: baseURL, token: token)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
