import SwiftUI

struct WelcomeView: View {
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 25) {
                
                Spacer()
                
                Image(systemName: "fork.knife.circle.fill")
                    .font(.system(size: 90))
                    .foregroundStyle(AresPalette.accent)
                
                Text("NutriPlan")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                
                Text("Plan your meals.\nTrack your nutrition.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                NavigationLink("Login") {
                    LoginView()
                }
                .buttonStyle(.borderedProminent)
                
                NavigationLink("Create Account") {
                    SignUpView()
                }
                .buttonStyle(.bordered)
                
                Spacer()
            }
            .padding()
        }
    }
}