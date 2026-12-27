import KettuKit
import SwiftUI
import UIKit

/// Use a native form for passwords and the system browser for provider consent.
struct TuttiSignIn: View {
  let core: TuttiWorkspace
  let finish: (AccountStatus) -> Void
  @Environment(\.openURL) private var openURL
  @State private var identifier = ""
  @State private var password = ""
  @State private var ticket = ""
  @State private var consent: TuttiWorkspace.Authorization?
  @State private var busy = false
  @State private var failed = false
  private var zh: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") == true }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          if consent == nil {
            TextField(zh ? "用户名或邮箱" : "Username or email", text: $identifier)
              .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(zh ? "密码" : "Password", text: $password).textContentType(.password)
          } else {
            TextField(zh ? "浏览器显示的一次性验证码" : "One-time code from your browser", text: $ticket)
              .textContentType(.oneTimeCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
          }
          Button {
            busy = true
            failed = false
            Task {
              defer { busy = false }
              do {
                let user = try await core.login(
                  identifier: identifier, password: password, authorization: consent, ticket: ticket)
                password = ""
                ticket = ""
                finish(.signedIn(user))
              } catch { failed = true }
            }
          } label: {
            HStack {
              Text(zh ? "登录" : "Sign in")
              Spacer()
              if busy { ProgressView() }
            }
          }
          .disabled(consent == nil ? identifier.isEmpty || password.isEmpty : ticket.isEmpty)
          if failed {
            Text(zh ? "登录失败，请检查网络和登录信息后重试。" : "Check your connection and sign-in details, then try again.")
              .foregroundStyle(.red)
          }
        } header: {
          Text("tutti.sparkon.cn")
        }
        if consent == nil {
          Section {
            ForEach(["GitHub", "Google"], id: \.self) { provider in
              Button(zh ? "使用 \(provider) 登录" : "Continue with \(provider)") {
                busy = true
                failed = false
                Task {
                  defer { busy = false }
                  do {
                    let auth = try await core.authorize(provider.lowercased())
                    consent = auth
                    openURL(auth.url)
                  } catch { failed = true }
                }
              }
            }
          }
          Section {
            Link(
              zh ? "注册或找回密码" : "Register or reset password", destination: TuttiWorkspace.site.appending(path: "login"))
          }
        } else {
          Button(zh ? "切换登录方式" : "Other sign-in methods") {
            consent = nil
            ticket = ""
            failed = false
          }
        }
      }
      .disabled(busy)
      .navigationTitle("Tutti")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(zh ? "取消" : "Cancel") { finish(.signedOut) }.disabled(busy)
        }
      }
    }
  }
}
