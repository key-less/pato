import SwiftUI

enum AccountAccessError: Error {
    case unavailable
}

struct AccountAccessView: View {
    let hasInvite: Bool
    let sendCode: (String) async throws -> Void
    let verifyCode: (String, String) async throws -> Void

    @State private var email = ""
    @State private var destination: String?
    @State private var code = ""
    @State private var errorText: String?
    @State private var resent = false
    @State private var isBusy = false
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field { case email, code }

    init(
        hasInvite: Bool = false,
        sendCode: @escaping (String) async throws -> Void,
        verifyCode: @escaping (String, String) async throws -> Void
    ) {
        self.hasInvite = hasInvite
        self.sendCode = sendCode
        self.verifyCode = verifyCode
    }

    private var accent: Color { Color(hex: 0xA64134) }
    private var muted: Color { Color(hex: 0x6C5A51) }
    private var isVerifying: Bool { destination != nil }
    private var submittedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedCode: String { code.filter { !$0.isWhitespace } }

    private var canSubmit: Bool {
        if isVerifying {
            return (6...10).contains(normalizedCode.count) &&
                normalizedCode.allSatisfy { $0.isASCII && $0.isNumber }
        }
        let parts = submittedEmail.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty &&
            !submittedEmail.contains(where: \.isWhitespace)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    wordmark
                    if !isVerifying && (focus == nil || geometry.size.height >= 580) {
                        AccessPond()
                            .frame(height: 204)
                            .transition(.opacity)
                    }
                    introduction
                    VStack(alignment: .leading, spacing: 14) {
                        if isVerifying { codeField } else { emailField }
                        if let errorText {
                            Label(errorText, systemImage: "exclamationmark.circle")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(accent)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("access-error")
                        } else if resent {
                            Label("Te enviamos otro código.", systemImage: "checkmark.circle")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(muted)
                                .accessibilityIdentifier("access-resent")
                        }
                        submitButton
                    }
                    if isVerifying { codeActions }
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 26)
                .padding(.top, 14)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isVerifying)
        }
        .background(Palette.cream.ignoresSafeArea())
        .tint(accent)
    }

    private var wordmark: some View {
        HStack(spacing: 9) {
            DuckImage(name: "duck-logo", size: 34)
                .frame(width: 42, height: 42)
                .background(Color(hex: 0xFCE6AA), in: RoundedRectangle(cornerRadius: 14))

            Text("Pato")
                .font(.system(.title2, design: .rounded, weight: .heavy))
                .foregroundStyle(Palette.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isVerifying {
                Image(systemName: "envelope.badge")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 54, height: 54)
                    .background(Color(hex: 0xF9E4D8), in: RoundedRectangle(cornerRadius: 17))
                    .accessibilityHidden(true)
                    .padding(.bottom, 5)
            }
            Text(isVerifying ? "Revisa tu correo" : "Un espacio para dos.")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if let destination {
                (Text("Enviamos un código a ") + Text(destination).bold() + Text(". Escríbelo para entrar."))
                    .font(.body)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(hasInvite ? "Entra con tu correo para abrir la invitación de tu pareja."
                               : "Escribe tu correo para entrar o crear tu cuenta. Te enviaremos un código.")
                    .font(.body)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emailField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tu correo")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                Image(systemName: "envelope")
                    .font(.body.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
                TextField("Tu correo", text: $email,
                          prompt: Text(verbatim: "nombre@ejemplo.com").foregroundStyle(muted))
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .disabled(isBusy)
                    .accessibilityLabel("Tu correo")
                    .accessibilityIdentifier("access-email")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(fieldBackground(.email))
        }
    }

    private var codeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Código del correo")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityHidden(true)
            TextField("Escribe el código", text: $code)
                .font(.system(.title3, design: .monospaced, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focus, equals: .code)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(fieldBackground(.code))
                .disabled(isBusy)
                .accessibilityLabel("Código del correo")
                .accessibilityIdentifier("access-code")
        }
    }

    private func fieldBackground(_ field: Field) -> some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(.white)
            .strokeBorder(focus == field ? accent : Color(hex: 0xDDCEC0), lineWidth: focus == field ? 2 : 1)
    }

    private var submitButton: some View {
        Button(action: submit) {
            HStack(spacing: 11) {
                if isBusy {
                    ProgressView().tint(.white)
                }
                Text(isVerifying ? "Entrar a Pato" : "Enviarme un código")
                    .font(.headline)
                if !isBusy {
                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 12)
            .background(accent, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(isBusy || !canSubmit)
        .accessibilityIdentifier("access-submit")
    }

    private var codeActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                changeEmail
                Spacer(minLength: 0)
                resendCode
            }
            VStack(alignment: .leading, spacing: 4) {
                changeEmail
                resendCode
            }
        }
        .font(.subheadline.weight(.semibold))
        .disabled(isBusy)
    }

    private var changeEmail: some View {
        Button("Cambiar correo") {
            destination = nil
            code = ""
            clearFeedback()
            focus = .email
        }
        .accessibilityIdentifier("access-change-email")
    }

    private var resendCode: some View {
        Button("Reenviar código") {
            guard let destination else { return }
            Task { await requestCode(for: destination, resending: true) }
        }
        .accessibilityIdentifier("access-resend-code")
    }

    private func clearFeedback() {
        errorText = nil
        resent = false
    }

    private func submit() {
        guard canSubmit, !isBusy else { return }
        if let destination {
            Task { await confirmCode(for: destination) }
        } else {
            let address = submittedEmail
            Task { await requestCode(for: address, resending: false) }
        }
    }

    @MainActor private func requestCode(for address: String, resending: Bool) async {
        guard !isBusy else { return }
        isBusy = true
        clearFeedback()
        defer { isBusy = false }
        do {
            try await sendCode(address)
            destination = address
            code = ""
            resent = resending
            focus = nil
        } catch {
            errorText = networkMessage(error)
                ?? "No pudimos enviar el código. Revisa el correo o vuelve a intentarlo en un momento."
        }
    }

    @MainActor private func confirmCode(for address: String) async {
        guard !isBusy else { return }
        isBusy = true
        clearFeedback()
        defer { isBusy = false }
        do {
            try await verifyCode(address, normalizedCode)
        } catch {
            errorText = networkMessage(error) ?? "El código es incorrecto o venció. Revísalo o pide uno nuevo."
        }
    }

    private func networkMessage(_ error: Error) -> String? {
        guard let error = error as? URLError,
              [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) else { return nil }
        return "No pudimos conectar. Revisa tu conexión e inténtalo de nuevo."
    }
}

private struct AccessPond: View {
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(colors: [Color(hex: 0xE3F2DE), Color(hex: 0xEFF6DC)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)

                Circle()
                    .fill(Color(hex: 0xFFE7A0))
                    .frame(width: 54, height: 54)
                    .position(x: size.width * 0.83, y: size.height * 0.23)

                Path { path in
                    path.move(to: CGPoint(x: 0, y: size.height * 0.65))
                    path.addCurve(to: CGPoint(x: size.width, y: size.height * 0.64),
                                  control1: CGPoint(x: size.width * 0.36, y: size.height * 0.37),
                                  control2: CGPoint(x: size.width * 0.66, y: size.height * 0.87))
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    path.addLine(to: CGPoint(x: 0, y: size.height))
                    path.closeSubpath()
                }
                .fill(Color(hex: 0xAADCD9))

                ForEach(0..<3) { index in
                    Ellipse()
                        .stroke(.white.opacity(0.58), lineWidth: 1.5)
                        .frame(width: 142 + CGFloat(index) * 49, height: 15 + CGFloat(index) * 11)
                        .position(x: size.width * 0.47, y: size.height * 0.83)
                }

                DuckImage(name: "duck-pareja", size: 174)
                    .position(x: size.width * 0.48, y: size.height * 0.49)

                Ellipse()
                    .fill(Color(hex: 0x6FAF98))
                    .frame(width: 29, height: 10)
                    .rotationEffect(.degrees(-13))
                    .position(x: size.width * 0.13, y: size.height * 0.86)

                Ellipse()
                    .fill(Color(hex: 0x7DB4A1))
                    .frame(width: 20, height: 7)
                    .rotationEffect(.degrees(14))
                    .position(x: size.width * 0.84, y: size.height * 0.75)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 27))
        .accessibilityHidden(true)
    }
}
