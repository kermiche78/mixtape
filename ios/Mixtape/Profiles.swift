import SwiftUI

// MARK: Modèles

struct ServerUser: Decodable {
    let id: String
    let name: String
    let admin: Bool
    let canManage: Bool
    let color: String?
}

struct ServerProfile: Decodable, Identifiable {
    let id: String
    let name: String
    let color: String?
    let code: String?
    let canManage: Bool
    let blocked: Bool
    let lastSeen: Double?

    var formattedCode: String {
        guard let code, code.count == 6 else { return code ?? "" }
        return String(code.prefix(3)) + " " + String(code.suffix(3))
    }

    var lastSeenText: String {
        guard let lastSeen, lastSeen > 0 else { return "Jamais connecté" }
        let s = Date().timeIntervalSince1970 - lastSeen
        if s < 600 { return "En ligne récemment" }
        if s < 3600 { return "Écouté il y a \(Int(s / 60)) min" }
        if s < 86400 { return "Écouté il y a \(Int(s / 3600)) h" }
        return "Écouté il y a \(Int(s / 86400)) j"
    }
}

struct ProfilesResponse: Decodable {
    let admin: ServerUser
    let profiles: [ServerProfile]
    let invite: String
    let colors: [String]
}

extension Color {
    init(hex: String?) {
        let text = (hex ?? "#888888").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(text, radix: 16) ?? 0x888888
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

struct ProfileAvatar: View {
    let name: String
    let color: String?
    var size: CGFloat = 34

    var body: some View {
        Circle()
            .fill(Color(hex: color))
            .frame(width: size, height: size)
            .overlay(
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}

private func inviteURL(_ base: String, _ profile: ServerProfile) -> URL? {
    URL(string: "\(base)?code=\(profile.code ?? "")")
}

private func inviteText(admin: String, _ profile: ServerProfile) -> String {
    "\(admin) t'invite à écouter sa musique sur Mixtape. Ton code : \(profile.formattedCode)"
}

// MARK: Ligne dans les Réglages (visible seulement par l'admin)

struct ProfilesSettingsSection: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var isAdmin = false

    var body: some View {
        Group {
            if isAdmin {
                Section {
                    NavigationLink {
                        ProfilesView()
                    } label: {
                        Label("Profils", systemImage: "person.2")
                    }
                } footer: {
                    Text("Invite des proches : chacun écoute ta musique depuis son navigateur, avec son propre code et ses playlists.")
                }
            }
        }
        .task {
            guard let api = library.api, let me = try? await api.me() else { return }
            isAdmin = me.admin
        }
    }
}

// MARK: Liste des profils

struct ProfilesView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var data: ProfilesResponse?
    @State private var error: String?
    @State private var showNew = false
    @State private var created: ServerProfile?
    @State private var toDelete: ServerProfile?
    @State private var toRecode: ServerProfile?

    var body: some View {
        List {
            if let data {
                Section {
                    HStack(spacing: 12) {
                        ProfileAvatar(name: data.admin.name, color: data.admin.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(data.admin.name).font(.body.weight(.semibold))
                            Text("C'est toi").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Tag(text: "Admin", color: .orange)
                    }
                    ForEach(data.profiles) { profile in
                        row(profile, invite: data.invite, admin: data.admin.name)
                    }
                } footer: {
                    if data.profiles.isEmpty {
                        Text("Touche + pour créer un profil. La personne recevra un lien : elle écoutera ta musique dans son navigateur, sans SideStore.")
                    } else {
                        Text("Glisse un profil vers la gauche pour le supprimer. Touche-le pour l'inviter, changer son code ou le bloquer.")
                    }
                }
            } else if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Button("Réessayer") { Task { await load() } }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Profils")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNew = true } label: { Image(systemName: "plus") }
                    .disabled(data == nil)
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showNew) {
            NewProfileSheet(colors: data?.colors ?? [], index: data?.profiles.count ?? 0) { profile in
                created = profile
                Task { await load() }
            }
        }
        .sheet(item: $created) { profile in
            CreatedProfileSheet(profile: profile, invite: data?.invite ?? "", admin: data?.admin.name ?? "")
        }
        .confirmationDialog("Supprimer le profil de \(toDelete?.name ?? "") ?", isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) {
                if let p = toDelete { Task { await delete(p) } }
            }
        } message: {
            Text("Son code ne marchera plus et ses playlists seront effacées.")
        }
        .confirmationDialog("Créer un nouveau code pour \(toRecode?.name ?? "") ?", isPresented: Binding(
            get: { toRecode != nil }, set: { if !$0 { toRecode = nil } }), titleVisibility: .visible) {
            Button("Nouveau code") {
                if let p = toRecode { Task { await update(p, ["newCode": true]) } }
            }
        } message: {
            Text("L'ancien code ne marchera plus. Il faudra lui renvoyer l'invitation.")
        }
    }

    @ViewBuilder
    private func row(_ profile: ServerProfile, invite: String, admin: String) -> some View {
        Menu {
            if let url = inviteURL(invite, profile) {
                ShareLink(item: url, message: Text(inviteText(admin: admin, profile))) {
                    Label("Envoyer l'invitation", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                Task { await update(profile, ["canManage": !profile.canManage]) }
            } label: {
                Label(profile.canManage ? "Retirer la modification" : "Autoriser à modifier la musique",
                      systemImage: profile.canManage ? "pencil.slash" : "pencil")
            }
            Button { toRecode = profile } label: { Label("Nouveau code", systemImage: "arrow.clockwise") }
            Button {
                Task { await update(profile, ["blocked": !profile.blocked]) }
            } label: {
                Label(profile.blocked ? "Débloquer" : "Bloquer", systemImage: profile.blocked ? "lock.open" : "lock")
            }
            Button(role: .destructive) { toDelete = profile } label: { Label("Supprimer", systemImage: "trash") }
        } label: {
            HStack(spacing: 12) {
                ProfileAvatar(name: profile.name, color: profile.color)
                    .opacity(profile.blocked ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text("\(profile.lastSeenText) · \(profile.formattedCode)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if profile.blocked {
                    Tag(text: "Bloqué", color: .red)
                } else {
                    Tag(text: profile.canManage ? "Peut modifier" : "Auditeur", color: .gray)
                }
            }
        }
        .swipeActions {
            Button(role: .destructive) { toDelete = profile } label: { Label("Supprimer", systemImage: "trash") }
        }
    }

    private func load() async {
        guard let api = library.api else { return }
        do {
            data = try await api.profiles()
            error = nil
        } catch {
            if data == nil { self.error = error.localizedDescription }
        }
    }

    private func update(_ profile: ServerProfile, _ fields: [String: Any]) async {
        guard let api = library.api else { return }
        _ = try? await api.updateProfile(id: profile.id, fields: fields)
        await load()
    }

    private func delete(_ profile: ServerProfile) async {
        guard let api = library.api else { return }
        try? await api.deleteProfile(id: profile.id)
        await load()
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color == .gray ? Color.secondary : color)
    }
}

// MARK: Nouveau profil

struct NewProfileSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let colors: [String]
    let index: Int
    let onCreated: (ServerProfile) -> Void

    @State private var name = ""
    @State private var color = ""
    @State private var canManage = false
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        ProfileAvatar(name: name.isEmpty ? "?" : name, color: color, size: 72)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("Nom", text: $name)
                        .focused($focused)
                        .textInputAutocapitalization(.words)
                    HStack(spacing: 14) {
                        Text("Couleur").foregroundStyle(.secondary)
                        Spacer()
                        ForEach(colors, id: \.self) { c in
                            Circle()
                                .fill(Color(hex: c))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(Color.primary, lineWidth: c == color ? 2 : 0).padding(-4))
                                .onTapGesture { color = c }
                        }
                    }
                } footer: {
                    Text("Le code à 6 chiffres est créé tout seul.")
                }
                Section {
                    Toggle("Peut modifier la musique", isOn: $canManage).tint(Color.accentPink)
                } footer: {
                    Text("Désactivé : la personne écoute toute ta bibliothèque, mais ne peut rien modifier.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Nouveau profil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Créer") { Task { await create() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear {
                if color.isEmpty, !colors.isEmpty { color = colors[index % colors.count] }
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() async {
        guard let api = library.api else { return }
        saving = true
        defer { saving = false }
        do {
            let profile = try await api.createProfile(name: name.trimmingCharacters(in: .whitespaces),
                                                      color: color, canManage: canManage)
            dismiss()
            onCreated(profile)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Profil créé : le code et l'invitation

struct CreatedProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: ServerProfile
    let invite: String
    let admin: String

    var body: some View {
        VStack(spacing: 18) {
            ProfileAvatar(name: profile.name, color: profile.color, size: 72)
                .padding(.top, 28)
            Text("\(profile.name) est prêt").font(.title2.weight(.bold))
            VStack(spacing: 4) {
                Text("Son code").font(.subheadline).foregroundStyle(.secondary)
                Text(profile.formattedCode)
                    .font(.system(size: 36, weight: .bold, design: .monospaced))
            }
            if let url = inviteURL(invite, profile) {
                ShareLink(item: url, message: Text(inviteText(admin: admin, profile))) {
                    Label("Envoyer l'invitation", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.accentPink, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 24)
            }
            Text("Le lien ouvre ta musique dans son navigateur et remplit son code tout seul.")
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
            Button("OK") { dismiss() }.padding(.bottom, 20)
        }
        .presentationDetents([.medium])
    }
}
