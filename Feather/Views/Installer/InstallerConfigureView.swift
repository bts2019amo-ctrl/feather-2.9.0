import CoreData
import NimbleViews
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct InstallerConfigureView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ipaURL: URL?
    @State private var p12URL: URL?
    @State private var provisionURL: URL?
    @State private var p12Password = ""
    @State private var appName = ""
    @State private var bundleID = ""
    @State private var removeURLSchemes = OptionsManager.shared.options.removeURLScheme
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var selectedIcon: UIImage?
    @State private var isChoosingIPA = false
    @State private var isChoosingP12 = false
    @State private var isChoosingProvision = false
    @State private var isPreparing = false
    @State private var isShowingError = false
    @State private var errorMessage = ""

    private var canInstall: Bool {
        ipaURL != nil && p12URL != nil && provisionURL != nil && !isPreparing
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 15) {
                    _section("Arquivo fonte", detail: "Selecione o aplicativo que será assinado.") {
                        _fileRow(
                            title: "Arquivo IPA",
                            hint: ".ipa ou .tipa",
                            fileName: ipaURL?.lastPathComponent,
                            systemImage: "doc.zipper",
                            tint: Color(red: 0.70, green: 0.39, blue: 0.96)
                        ) {
                            isChoosingIPA = true
                        }
                    }

                    _section("Certificado de assinatura", detail: "O certificado e o perfil precisam pertencer ao mesmo conjunto.") {
                        VStack(spacing: 10) {
                            _fileRow(
                                title: "Certificado P12",
                                hint: "Arquivo .p12",
                                fileName: p12URL?.lastPathComponent,
                                systemImage: "key.horizontal",
                                tint: Color(red: 0.92, green: 0.49, blue: 0.76)
                            ) {
                                isChoosingP12 = true
                            }
                            _fileRow(
                                title: "Perfil de Provisionamento",
                                hint: "Arquivo .mobileprovision",
                                fileName: provisionURL?.lastPathComponent,
                                systemImage: "person.text.rectangle",
                                tint: Color(red: 0.54, green: 0.49, blue: 0.97)
                            ) {
                                isChoosingProvision = true
                            }
                            SecureField("Senha do P12 (se houver)", text: $p12Password)
                                .textContentType(.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 14)
                                .frame(height: 48)
                                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    _section("Substituir identidade", detail: "Deixe em branco para manter os dados originais.") {
                        VStack(alignment: .leading, spacing: 11) {
                            _labeledField("NOME DO APP") {
                                TextField("Manter original", text: $appName)
                                    .textInputAutocapitalization(.words)
                                    .autocorrectionDisabled()
                            }
                            _labeledField("BUNDLE ID") {
                                TextField("Manter original", text: $bundleID)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.URL)
                            }
                        }
                    }

                    _section("Ícone do app", detail: "Opcional") {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            HStack(spacing: 13) {
                                Group {
                                    if let selectedIcon {
                                        Image(uiImage: selectedIcon)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Image(systemName: "photo.on.rectangle.angled")
                                            .font(.system(size: 21, weight: .medium))
                                            .foregroundStyle(Color(red: 0.87, green: 0.48, blue: 0.82))
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(selectedIcon == nil ? "Escolher das Fotos" : "Trocar imagem")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("Use uma imagem quadrada para o ícone")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(11)
                            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    _section("Modificações de segurança", detail: nil) {
                        Toggle(isOn: $removeURLSchemes) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Remover esquemas URL")
                                    .font(.subheadline.weight(.semibold))
                                Text("Impede que outros apps abram este aplicativo por links personalizados.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(Color(red: 0.77, green: 0.35, blue: 0.86))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 22)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .navigationTitle("Configurar e Instalar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancelar") { dismiss() }
                        .disabled(isPreparing)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: _prepareInstall) {
                    HStack {
                        if isPreparing {
                            ProgressView().tint(.white)
                            Text("Assinando e instalando…")
                        } else {
                            Text("Instalar")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .frame(height: 58)
                    .background(
                        LinearGradient(
                            colors: canInstall
                                ? [Color(red: 0.79, green: 0.30, blue: 0.70), Color(red: 0.48, green: 0.25, blue: 0.85)]
                                : [Color.gray.opacity(0.65), Color.gray.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canInstall)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .background {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(Color.black.opacity(0.22))
                }
            }
            .sheet(isPresented: $isChoosingIPA) {
                FileImporterRepresentableView(
                    allowedContentTypes: [.ipa, .tipa],
                    onDocumentsPicked: { urls in ipaURL = urls.first }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isChoosingP12) {
                FileImporterRepresentableView(
                    allowedContentTypes: [.p12],
                    onDocumentsPicked: { urls in p12URL = urls.first }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isChoosingProvision) {
                FileImporterRepresentableView(
                    allowedContentTypes: [.mobileProvision],
                    onDocumentsPicked: { urls in provisionURL = urls.first }
                )
                .ignoresSafeArea()
            }
            .onChange(of: selectedPhoto) { photo in
                guard let photo else { return }
                Task {
                    guard
                        let data = try? await photo.loadTransferable(type: Data.self),
                        let image = UIImage(data: data)?.resizeToSquare()
                    else { return }
                    selectedIcon = image
                }
            }
            .alert("Não foi possível continuar", isPresented: $isShowingError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage)
            }
        }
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

    @ViewBuilder
    private func _fileRow(
        title: String,
        hint: String,
        fileName: String?,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(fileName ?? hint)
                        .font(.caption)
                        .foregroundStyle(fileName == nil ? Color.white.opacity(0.55) : tint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: fileName == nil ? "plus.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(fileName == nil ? .secondary : Color.green)
            }
            .padding(11)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func _labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.bold))
                .tracking(0.9)
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 13)
                .frame(height: 46)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private func _prepareInstall() {
        guard let ipaURL, let p12URL, let provisionURL else { return }
        guard FR.checkPasswordForCertificate(for: p12URL, with: p12Password, using: provisionURL) else {
            _showError("Confira se o P12, o perfil de provisionamento e a senha correspondem.")
            return
        }

        isPreparing = true
        if let existingCertificate = _matchingCertificate(p12URL: p12URL, provisionURL: provisionURL) {
            _importIPA(ipaURL, certificateUUID: existingCertificate.uuid)
            return
        }

        FR.handleCertificateFiles(
            p12URL: p12URL,
            provisionURL: provisionURL,
            p12Password: p12Password,
            certificateName: "Lopfinder"
        ) { error in
            guard error == nil else {
                isPreparing = false
                _showError(error?.localizedDescription ?? "Não foi possível importar o certificado.")
                return
            }
			guard let uuid = _matchingCertificate(p12URL: p12URL, provisionURL: provisionURL)?.uuid else {
				isPreparing = false
				_showError("O certificado foi importado, mas não foi possível selecioná-lo.")
				return
            }
            _importIPA(ipaURL, certificateUUID: uuid)
        }
    }

    private func _matchingCertificate(p12URL: URL, provisionURL: URL) -> CertificatePair? {
        guard
            let selectedP12 = try? Data(contentsOf: p12URL),
            let selectedProvision = try? Data(contentsOf: provisionURL)
        else { return nil }

        return Storage.shared.getAllCertificates().first { certificate in
            guard
                let storedP12URL = Storage.shared.getFile(.certificate, from: certificate),
                let storedProvisionURL = Storage.shared.getFile(.provision, from: certificate),
                let storedP12 = try? Data(contentsOf: storedP12URL),
                let storedProvision = try? Data(contentsOf: storedProvisionURL)
            else { return false }
            return storedP12 == selectedP12 && storedProvision == selectedProvision
        }
    }

    private func _importIPA(_ ipaURL: URL, certificateUUID: String?) {
        guard let certificateUUID else {
            isPreparing = false
            _showError("Não foi possível identificar o certificado importado.")
            return
        }

        let startedAt = Date()
        FR.handlePackageFile(ipaURL) { error in
            guard error == nil else {
                isPreparing = false
                _showError(error?.localizedDescription ?? "Não foi possível abrir este arquivo IPA.")
                return
            }

            let request: NSFetchRequest<Imported> = Imported.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: false)]
            request.predicate = NSPredicate(format: "date >= %@", startedAt as NSDate)
            request.fetchLimit = 1

            guard
                let apps = try? Storage.shared.context.fetch(request),
                let importedApp = apps.first
            else {
                isPreparing = false
                _showError("O IPA foi processado, mas não apareceu na biblioteca.")
                return
            }

            _sign(importedApp, certificateUUID: certificateUUID)
        }
    }

    private func _sign(_ app: Imported, certificateUUID: String) {
        guard let certificate = Storage.shared.getAllCertificates().first(where: { $0.uuid == certificateUUID }) else {
            isPreparing = false
            _showError("Não foi possível localizar o certificado selecionado.")
            return
        }

        var options = OptionsManager.shared.options
        if options.ppqProtection, let identifier = app.identifier, certificate.ppQCheck {
            options.appIdentifier = "\(identifier).\(options.ppqString)"
        }
        if let identifier = app.identifier, let replacement = options.identifiers[identifier] {
            options.appIdentifier = replacement
        }
        if let name = app.name, let replacement = options.displayNames[name] {
            options.appName = replacement
        }
        if let override = appName.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            options.appName = override
        }
        if let override = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            options.appIdentifier = override
        }
        options.removeURLScheme = removeURLSchemes
        options.post_installAppAfterSigned = true

        FR.signPackageFile(
            app,
            using: options,
            icon: selectedIcon,
            certificate: certificate
        ) { error in
            guard error == nil else {
                isPreparing = false
                _showError(error?.localizedDescription ?? "Não foi possível assinar este aplicativo.")
                return
            }

            isPreparing = false
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                NotificationCenter.default.post(name: Notification.Name("Feather.installApp"), object: nil)
            }
        }
    }

    private func _showError(_ message: String) {
        errorMessage = message
        isShowingError = true
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
