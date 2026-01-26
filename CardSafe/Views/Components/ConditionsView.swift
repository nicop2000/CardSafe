//
//  ConditionsView.swift
//  CardSafe
//
//  Created by Nico Petersen on 10.06.25.
//

import SwiftUI

struct ConditionsView: View {
    @Binding var cashWithdrawalChargeOwnCurrency: String
    @Binding var cashWithdrawalChargeForeignCurrency: String
    @Binding var paymentForeignCurrencyCharge: String
    @Binding var annualFee: String
    @Binding var payoffInfo: String

    var body: some View {
        Section {
            LabeledTextField(
                label: "Gebühr für Bargeldabhebung in eigener Währung",
                text: $cashWithdrawalChargeOwnCurrency
            )
            LabeledTextField(
                label: "Gebühr für Bargeldabhebung in Fremdwährung",
                text: $cashWithdrawalChargeForeignCurrency
            )
            LabeledTextField(
                label: "Gebühr für Zahlungen in Fremdwährung",
                text: $paymentForeignCurrencyCharge
            )
            LabeledTextField(
                label: "Jahresgebühr",
                text: $annualFee
            )
            LabeledTextField(
                label: "Rückzahlungsinformationen",
                text: $payoffInfo
            )
        } header: {
            Text("Konditionen")
        }
    }
}

#Preview {
    ConditionsView(
        cashWithdrawalChargeOwnCurrency: .constant("1"),
        cashWithdrawalChargeForeignCurrency: .constant("2"),
        paymentForeignCurrencyCharge: .constant("3"),
        annualFee: .constant("4"),
        payoffInfo: .constant("5")
    )
}
