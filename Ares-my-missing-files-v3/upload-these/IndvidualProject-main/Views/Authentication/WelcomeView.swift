import SwiftUI

struct WelcomeView: View {

    @EnvironmentObject var session: AppSession

    var body: some View {
        NavigationStack {
            VStack(spacing: 25) {

                Spacer()

                AresBrandHeader(
                    subtitle: "Train smarter, eat better and grow with a community that has your back.",
                    logoSize: 150
                )

                if let notice = session.signedOutNotice {
                    Label(notice, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(AresPalette.secondaryLabel)
                        .multilineTextAlignment(.center)
                }

                Spacer()

                NavigationLink {
                    LoginView()
                } label: {
                    Text("Log In")
                        .font(.headline)
                        .frame(maxWidth: 360, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)

                NavigationLink {
                    SignUpView()
                } label: {
                    Text("Create Account")
                        .font(.headline)
                        .frame(maxWidth: 360, minHeight: 44)
                }
                .buttonStyle(.bordered)

                Spacer()
            }
            .padding()
            .background(AresPalette.systemBackground.ignoresSafeArea())
            .tint(AresPalette.accent)
        }
    }
}
