import CoreData
import CryptoKit
import Security
import SwiftUI
import UIKit

struct InstallerConfigureView: View {
    @Environment(\.dismiss) private var dismiss

    let onInstallReady: (Imported) -> Void

    @State private var manifest: RemoteIPAManifest?
    @State private var preparedIPA: Imported?
    @State private var signature: RemoteIPASignature?
    @State private var isLoading = false
    @State private var isPreparingInstall = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 15) {
                    _section("IPA remota", detail: "Somente o arquivo publicado no servidor Lopfinder pode ser instalado.") {
                        if isLoading {
                            HStack(spacing: 11) {
                                ProgressView().tint(.white)
                                Text("Verificando a IPA e sua integridade…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                        } else if let manifest, let preparedIPA {
                            _infoRow(
                                title: preparedIPA.name ?? manifest.appName,
                                value: "Versão \(preparedIPA.version ?? manifest.appVersion)",
                                systemImage: "app.fill",
                                tint: Color(red: 0.70, green: 0.39, blue: 0.96)
                            )
                            _infoRow(title: "Bundle ID", value: manifest.bundleIdentifier, systemImage: "number", tint: .cyan)
                            _infoRow(title: "Arquivo", value: manifest.fileName, systemImage: "doc.zipper", tint: .pink)
                            _infoRow(title: "Tamanho", value: _formattedSize(manifest.sizeBytes), systemImage: "externaldrive", tint: .mint)
                            _infoRow(title: "Publicada", value: _formattedDate(manifest.updatedAt), systemImage: "clock", tint: .orange)
                            Text("SHA-256 verificado: \(manifest.sha256.lowercased())")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                            Button {
                                Task { await _refresh() }
                            } label: {
                                Label("Verificar atualização", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isPreparingInstall)
                        } else {
                            Text("Nenhuma IPA assinada foi publicada ainda. Publique a IPA pelo site Lopfinder e toque em verificar.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                            Button {
                                Task { await _refresh() }
                            } label: {
                                Label("Tentar novamente", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    _section("Certificado associado", detail: "Informações públicas lidas do embedded.mobileprovision da IPA remota.") {
                        if let signature {
                            _infoRow(title: "Perfil", value: signature.profileName, systemImage: "person.text.rectangle", tint: Color(red: 0.54, green: 0.49, blue: 0.97))
                            _infoRow(title: "Equipe", value: signature.teamName, systemImage: "person.3.fill", tint: .cyan)
                            _infoRow(title: "Team ID", value: signature.teamIdentifiers, systemImage: "checkmark.seal.fill", tint: .mint)
                            _infoRow(title: "Validade do perfil", value: signature.expiration, systemImage: "calendar", tint: .orange)
                            VStack(alignment: .leading, spacing: 9) {
                                Text(signature.certificates.count == 1 ? "CERTIFICADO NO PERFIL" : "CERTIFICADOS PERMITIDOS PELO PERFIL")
                                    .font(.caption2.weight(.bold))
                                    .tracking(0.8)
                                    .foregroundStyle(.secondary)
                                ForEach(signature.certificates) { certificate in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(certificate.subject)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text("SHA-256: \(certificate.fingerprint)")
                                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(11)
                                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        } else {
                            Text(isLoading ? "Lendo o perfil de assinatura…" : "Os dados do certificado aparecerão depois que a IPA remota for validada.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.68, blue: 0.72))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 22)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .navigationTitle("IPA Lopfinder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .disabled(isPreparingInstall)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: _installRemoteIPA) {
                    HStack {
                        if isPreparingInstall {
                            ProgressView().tint(.white)
                            Text("Preparando instalação…")
                        } else {
                            Text("Instalar IPA remota")
                            Spacer()
                            Image(systemName: "arrow.down.to.line")
                        }
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .frame(height: 58)
                    .background(
                        LinearGradient(
                            colors: preparedIPA != nil && !isLoading
                                ? [Color(red: 0.79, green: 0.30, blue: 0.70), Color(red: 0.48, green: 0.25, blue: 0.85)]
                                : [Color.gray.opacity(0.65), Color.gray.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(preparedIPA == nil || isLoading || isPreparingInstall)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .background {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(Color.black.opacity(0.22))
                }
            }
        }
        .task { await _refresh() }
    }

    @ViewBuilder
    private func _section<Content: View>(
        _ title: String,
        detail: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.bold))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.18))
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private func _infoRow(title: String, value: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    @MainActor
    private func _refresh() async {
        guard !isLoading, !isPreparingInstall else { return }
        isLoading = true
        errorMessage = nil
        preparedIPA = nil
        signature = nil
        manifest = nil

        do {
            let (latest, packageURL) = try await RemoteIPAClient.fetchLatestVerifiedIPA()
            let startedAt = Date()

            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                FR.handlePackageFile(packageURL) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }

            let request: NSFetchRequest<Imported> = Imported.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
            request.predicate = NSPredicate(format: "date >= %@", startedAt as NSDate)
            request.fetchLimit = 1
            guard
                let importedApps = try? Storage.shared.context.fetch(request),
                let importedApp = importedApps.first
            else {
                throw RemoteIPAScreenError.importNotFound
            }

            guard importedApp.identifier == latest.bundleIdentifier else {
                Storage.shared.deleteApp(for: importedApp)
                throw RemoteIPAScreenError.bundleIdentifierMismatch
            }

            let profileSummary = try _signatureSummary(for: importedApp)
            _removePreviousRemoteImport(except: importedApp.uuid)
            if let uuid = importedApp.uuid {
                UserDefaults.standard.set(uuid, forKey: "Lopfinder.remoteImportedUUID")
            }

            manifest = latest
            preparedIPA = importedApp
            signature = profileSummary
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    private func _signatureSummary(for importedApp: Imported) throws -> RemoteIPASignature {
        guard let appDirectory = Storage.shared.getAppDirectory(for: importedApp) else {
            throw RemoteIPAScreenError.appDirectoryMissing
        }

        let profileURL = appDirectory.appendingPathComponent("embedded.mobileprovision")
        guard let profile = CertificateReader(profileURL).decoded else {
            throw RemoteIPAScreenError.profileMissing
        }
        guard profile.ExpirationDate > Date() else {
            throw RemoteIPAScreenError.profileExpired
        }
        guard let publicCertificates = profile.DeveloperCertificates, !publicCertificates.isEmpty else {
            throw RemoteIPAScreenError.certificateMissing
        }

        let certificates = publicCertificates.enumerated().map { index, data in
            let certificate = SecCertificateCreateWithData(nil, data as CFData)
            let subject = certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? }
                ?? "Certificado público \(index + 1)"
            let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return RemoteIPACertificateIdentity(subject: subject, fingerprint: fingerprint)
        }

        let expiration = DateFormatter.localizedString(from: profile.ExpirationDate, dateStyle: .medium, timeStyle: .none)
        return RemoteIPASignature(
            profileName: profile.Name,
            teamName: profile.TeamName,
            teamIdentifiers: profile.TeamIdentifier.joined(separator: ", "),
            expiration: expiration,
            certificates: certificates
        )
    }

    private func _removePreviousRemoteImport(except currentUUID: String?) {
        guard
            let previousUUID = UserDefaults.standard.string(forKey: "Lopfinder.remoteImportedUUID"),
            previousUUID != currentUUID
        else { return }

        let request: NSFetchRequest<Imported> = Imported.fetchRequest()
        request.predicate = NSPredicate(format: "uuid == %@", previousUUID)
        request.fetchLimit = 1
        if let previousApps = try? Storage.shared.context.fetch(request), let previous = previousApps.first {
            Storage.shared.deleteApp(for: previous)
        }
    }

    private func _installRemoteIPA() {
        guard let preparedIPA else { return }
        isPreparingInstall = true
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            onInstallReady(preparedIPA)
        }
    }

    private func _formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func _formattedDate(_ raw: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        guard let date else { return raw }
        return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
    }
}

private struct RemoteIPASignature {
    let profileName: String
    let teamName: String
    let teamIdentifiers: String
    let expiration: String
    let certificates: [RemoteIPACertificateIdentity]
}

private struct RemoteIPACertificateIdentity: Identifiable {
    let subject: String
    let fingerprint: String
    var id: String { fingerprint }
}

private enum RemoteIPAScreenError: LocalizedError {
    case importNotFound
    case bundleIdentifierMismatch
    case appDirectoryMissing
    case profileMissing
    case profileExpired
    case certificateMissing

    var errorDescription: String? {
        switch self {
        case .importNotFound:
            return "A IPA passou pelo download, mas não apareceu na biblioteca interna."
        case .bundleIdentifierMismatch:
            return "O Bundle ID do app dentro da IPA não corresponde ao manifesto do servidor. A instalação foi bloqueada."
        case .appDirectoryMissing:
            return "Não foi possível abrir o app contido na IPA remota."
        case .profileMissing:
            return "A IPA não contém um perfil de provisionamento legível e não pode ser instalada por este fluxo."
        case .profileExpired:
            return "O perfil de provisionamento da IPA venceu. A instalação foi bloqueada."
        case .certificateMissing:
            return "O perfil da IPA não contém certificados públicos de assinatura."
        }
    }
}
