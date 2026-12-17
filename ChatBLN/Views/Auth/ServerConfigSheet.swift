import SwiftUI

struct ServerConfigSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings
    let apiClient: APIClient
    var onServerChange: (() -> Void)?

    @State private var urlInput: String = ""
    @State private var isTestingConnection: Bool = false
    @State private var healthResultMessage: String?
    @State private var healthResultSuccess: Bool = false

    private var server: String? {
        let normalized = AppSettings.normalizeBaseURL(urlInput)
        guard let url = URL(string: normalized), url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !normalized.dropFirst((url.scheme?.count ?? 0) + 3).contains("://") else { return nil }
        return normalized
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://chat-bln.fishu.io.vn", text: $urlInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())

                    Button {
                        urlInput = AppSettings.defaultBaseURL
                    } label: {
                        Label("Máy chủ Production (chat-bln.fishu.io.vn)", systemImage: "globe.asia.australia")
                            .frame(minHeight: 36)
                    }

                    Button {
                        urlInput = AppSettings.simulatorBaseURL
                    } label: {
                        Label("Máy ảo Simulator (127.0.0.1:8088)", systemImage: "laptopcomputer.and.iphone")
                            .frame(minHeight: 36)
                    }
                } header: {
                    Text("Địa chỉ Máy chủ Backend")
                } footer: {
                    Text("Mặc định kết nối HTTPS qua https://chat-bln.fishu.io.vn. Khi chạy nội bộ có thể chọn Simulator (127.0.0.1:8088) hoặc nhập IP LAN (http://192.168.1.10:8088).")
                }

                if server == nil {
                    Text("Địa chỉ máy chủ không hợp lệ.").foregroundStyle(.red)
                } else if onServerChange != nil && server != settings.normalizedBaseURL {
                    Text("Đổi máy chủ cần đăng nhập lại. Bản nháp vẫn được giữ cho máy chủ cũ.")
                }

                Section("Kiểm tra trạng thái máy chủ") {
                    Button {
                        Task {
                            await testConnection()
                        }
                    } label: {
                        HStack {
                            Label("Kiểm tra kết nối (/api/health)", systemImage: "bolt.horizontal")
                            Spacer()
                            if isTestingConnection {
                                ProgressView()
                            }
                        }
                        .frame(minHeight: 36)
                    }
                    .disabled(isTestingConnection || server == nil)

                    if let healthResultMessage {
                        Label(
                            healthResultMessage,
                            systemImage: healthResultSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(healthResultSuccess ? Color(.systemGreen) : Color(.systemRed))
                    }
                }

                if let wsPreview = previewWebSocketURL {
                    Section("Kênh STOMP 1.2 Realtime tương ứng") {
                        Text(wsPreview)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Máy chủ Backend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Huỷ") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        guard let server else { return }
                        if server != settings.normalizedBaseURL {
                            guard KeychainService.deleteToken() else {
                                healthResultSuccess = false
                                healthResultMessage = "Không thể đóng phiên cũ. Vui lòng thử lại."
                                return
                            }
                            onServerChange?()
                            settings.updateBaseURL(server)
                        }
                        dismiss()
                    }
                    .disabled(server == nil)
                    .fontWeight(.semibold)
                }
            }
            .onChange(of: urlInput) { _, _ in healthResultMessage = nil }
            .onAppear {
                urlInput = settings.baseURLString
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var previewWebSocketURL: String? {
        let normalized = AppSettings.normalizeBaseURL(urlInput)
        guard var components = URLComponents(string: normalized) else { return nil }
        components.scheme = (components.scheme?.lowercased() == "https") ? "wss" : "ws"
        components.path = "/ws-native"
        return components.url?.absoluteString
    }

    private func testConnection() async {
        guard let server else { return }
        isTestingConnection = true
        healthResultMessage = nil
        defer { isTestingConnection = false }
        do {
            let health = try await apiClient.checkHealth(at: server)
            guard server == AppSettings.normalizeBaseURL(urlInput) else { return }
            healthResultSuccess = true
            healthResultMessage = "Kết nối thành công: \(health.status) — \(health.message ?? "Máy chủ sẵn sàng")"
        } catch {
            guard server == AppSettings.normalizeBaseURL(urlInput) else { return }
            healthResultSuccess = false
            healthResultMessage = error.localizedDescription
        }
    }
}
