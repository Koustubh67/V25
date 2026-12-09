import SwiftUI

struct EditProfileView: View {
    @Bindable var viewModel: ProfileViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username", text: $viewModel.editUsername)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Username")
                } footer: {
                    if let message = viewModel.usernameValidationMessage {
                        Text(message).foregroundStyle(Theme.leather)
                    } else {
                        Text("Shown on leaderboards.")
                    }
                }

                Section("Country") {
                    Picker("Country", selection: $viewModel.editCountryCode) {
                        ForEach(Countries.all) { country in
                            Text("\(country.flag)  \(country.name)").tag(country.code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task {
                                if await viewModel.saveProfile() { dismiss() }
                            }
                        }
                        .disabled(viewModel.usernameValidationMessage != nil)
                    }
                }
            }
        }
    }
}
