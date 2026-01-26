//
//  PasswordSetupView.swift
//  CardSafe
//
//  Created by Nico Petersen on 12.06.25.
//


import SwiftUI

struct PasswordSetupView: View {
    @Binding var passwordSet: Bool
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showMismatchAlert = false
    let keychain = KeychainAccessor()
    let isSetUp: Bool

    var body: some View {
        VStack(alignment: .leading) {
            Group {
                Text("Setze ein Passwort für die App")
                + Text("Das Passwort wird benötigt, um auf deine gespeicherten Karten zuzugreifen.")
                Text("Hinweis: Du kannst es später in den Einstellungen ändern.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 1)
            Spacer()
            SecureField("Passwort eingeben", text: $password)
                .textFieldStyle(RoundedBorderTextFieldStyle())
            SecureField("Passwort wiederholen", text: $confirmPassword)
                .textFieldStyle(RoundedBorderTextFieldStyle())
            Button("Passwort speichern") {
                guard !password.isEmpty, password == confirmPassword else {
                    showMismatchAlert = true
                    return
                }
                keychain.saveLockPassword(password)
                passwordSet = true
            }
            .buttonStyle(.borderedProminent)
            .alert("Die Passwörter stimmen nicht überein", isPresented: $showMismatchAlert) {
                Button("Erneut versuchen", role: .cancel) { }
            }
            Group {
                Text("Merke Dir das Passwort gut, denn es kann nicht wiederhergestellt werden.")
                Text("Du kannst die App auch mit biometrischen Merkmalen entsperren, wenn Dein Gerät dies unterstützt.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.top, 5)
            Spacer()
        }
        .padding()
        .navigationTitle(isSetUp ? "CardSafe Setup" : "Passwort ändern")
    }
}
