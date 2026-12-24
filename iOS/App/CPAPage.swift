import SwiftUI

struct CPAPage: View {
    let save: (CPA) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saved = CPA.read()
    @State private var address = ""
    @State private var model = ""
    @State private var key = ""
    @State private var models = [String]()
    @State private var message: String?
    @State private var busy = false
    @State private var task: Task<Void, Never>?

    private var endpoint: URL? { CPA.endpoint(address) }
    private var reuse: Bool { saved?.key(for: endpoint) != nil && key.isEmpty }

    var body: some View {
        FlightPage(title: "CLIProxyAPI", id: "cpa.done", close: { dismiss() }) {
            FlightSection(title: "OpenAI-compatible server", footer: "Use a server reachable from this iPhone. Localhost means this phone. The API key is saved in Keychain.") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Base URL").font(.subheadline.bold())
                    TextField("https://proxy.example.com/v1", text: $address)
                        .keyboardType(.URL).accessibilityIdentifier("cpa.url")
                    Divider()
                    Text("API key").font(.subheadline.bold())
                    SecureField(reuse ? "Using saved key" : "Optional for a keyless server", text: $key)
                        .accessibilityIdentifier("cpa.key")
                }.padding(18)
            }
            if endpoint?.scheme?.lowercased() == "http" {
                Text("HTTP is unencrypted. Anyone able to monitor this network could read your key, screen and requests or alter commands. Use HTTPS whenever possible.")
                    .font(.footnote.bold()).foregroundStyle(.red).padding(.horizontal, 16)
            }
            FlightSection(title: "Model", footer: "Choose a model that supports images, streaming and tool calls. Loading the list sends only your key to the server.") {
                TextField("Model ID", text: $model).padding(18).accessibilityIdentifier("cpa.model")
                if !models.isEmpty {
                    Picker("Available models", selection: $model) {
                        if !models.contains(model) { Text("Choose a model").tag(model) }
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }.padding(.horizontal, 18)
                }
                Button("Load models") { submit(list: true) }.buttonStyle(FlightTextButton())
            }
            Text("During calls, your proxy and its upstream provider receive screenshots and transcribed requests. Speech recognition runs on this iPhone. Saving may download Apple’s speech model for your language.")
                .modifier(SmallPrint())
        } bottom: {
            VStack {
                if let message { Text(message).font(.footnote).multilineTextAlignment(.center) }
                Button(busy ? "Please wait…" : "Save and use CLIProxyAPI") { submit(list: false) }
                    .buttonStyle(FlightButton()).accessibilityIdentifier("cpa.save")
            }.padding(.horizontal, 22)
        }
        .disabled(busy)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .onAppear {
            address = saved?.base.absoluteString ?? ""
            model = saved?.model ?? ""
        }
        .onChange(of: address) { models = []; message = nil }
        .onChange(of: key) { models = []; message = nil }
        .onDisappear { task?.cancel() }
    }

    private func submit(list: Bool) {
        guard let endpoint else {
            message = "Enter an HTTPS URL or a local HTTP address without credentials, query or fragment."
            return
        }
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard list || !id.isEmpty else { message = "Enter a model ID."; return }
        let token = key.isEmpty ? saved?.key(for: endpoint) ?? "" : key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.utf8.allSatisfy({ (33...126).contains($0) }) else { message = "Check the API key for spaces or line breaks."; return }
        let config = CPA(base: endpoint, model: id, key: token)
        busy = true
        message = nil
        task = Task {
            defer { busy = false }
            do {
                if list {
                    let session = URLSession(configuration: .ephemeral)
                    defer { session.invalidateAndCancel() }
                    let (data, response) = try await session.data(for: config.request("models"), delegate: CPAEndpoint())
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else { message = "HTTP \(status). Check the URL and API key."; return }
                    struct Catalog: Decodable {
                        struct Model: Decodable { let id: String }
                        let data: [Model]
                    }
                    models = Set(try JSONDecoder().decode(Catalog.self, from: data).data.map(\.id)).sorted()
                    if models.isEmpty { message = "No models returned. Enter an ID manually." }
                } else {
                    try await CPASpeech.prepare()
                    try Task.checkCancellation()
                    if save(config) { dismiss() } else { message = "Finish any call and unlock your phone to save." }
                }
            } catch {
                message = list ? "Couldn’t load models. Check the URL or enter the ID manually." : "On-device speech is unavailable. Check your language, storage and internet connection."
            }
        }
    }
}
