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
            UUSAYUnifiedPage(
                title: "连接节点",
                leadingMode: store.isConnected ? .close : .none
            ) {
                VStack(spacing: 12) {
                    UUSAYPrismMark(size: 64, accent: store.prefs.accentTheme.color)
                    Text("连接你的主机")
                        .font(.title3.weight(.semibold))
                    Text("服务器地址只保存在本机；口令仅加密存入这台设备的钥匙串，不会上传到任何第三方。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)

                UUSAYCardGroup("服务器信息") {
                    TextField("备注名称（如 uusay-001）", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                    UUSAYCardDivider()
                    TextField("https://你的域名/专属路径", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                    UUSAYCardDivider()
                    SecureField("管理口令", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                }

                if let errorText {
                    UUSAYCardGroup {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                            Spacer()
                        }
                        .padding(16)
                    }
                }

                Button {
                    Task { await connectNow() }
                } label: {
                    HStack {
                        Spacer()
                        if isConnecting {
                            ProgressView()
                                .tint(.white)
                                .padding(.trailing, 6)
                            Text("正在验证...")
                                .fontWeight(.semibold)
                        } else {
                            Text("验证并连接")
                                .fontWeight(.semibold)
                        }
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .frame(height: 52)
                    .background(
                        Capsule()
                            .fill(isDisabled ? Color.primary.opacity(0.25) : store.prefs.accentTheme.color)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
            }
            .interactiveDismissDisabled(!store.isConnected)
        }
    }

    private var isDisabled: Bool {
        isConnecting || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || token.trimmingCharacters(in: .whitespaces).isEmpty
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
