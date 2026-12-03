import Testing
@testable import CodeDropCore

/// All messages are synthetic: formats modelled on common senders, never real messages.
struct Sample: CustomTestStringConvertible, Sendable {
    let text: String
    let code: String?
    var domain: String? = nil
    var transaction = false
    var testDescription: String { String(text.prefix(60)) }
}

let positives: [Sample] = [
    // Generic / global services
    Sample(text: "G-482913 is your Google verification code.", code: "G-482913"),
    Sample(text: "Your Apple ID Code is: 381920. Don't share it with anyone.", code: "381920"),
    Sample(text: "Your Microsoft account security code is 7731", code: "7731"),
    Sample(text: "WhatsApp code 123-456. Don't share this code with others", code: "123-456"),
    Sample(text: "Telegram code: 55218\n\nDo not give this code to anyone, even if they say they are from Telegram!", code: "55218"),
    Sample(text: "Use verification code 902211 for Instagram authentication.", code: "902211"),
    Sample(text: "Your Uber code: 4821. Never share this code.", code: "4821"),
    Sample(text: "Amazon: Your one-time password is 667120. Don't share it.", code: "667120"),
    Sample(text: "LinkedIn: Your verification code is 838191.", code: "838191"),
    Sample(text: "Your GitHub authentication code is 49201837", code: "49201837"),
    Sample(text: "Your login code for Discord is AB12CD.", code: "AB12CD"),
    Sample(text: "Netflix: Your sign-in code is 7621. It expires in 15 minutes.", code: "7621"),
    Sample(text: "PayPal: 182733 is your security code. Don't share your code.", code: "182733"),
    Sample(text: "Your verification code is 621 904", code: "621 904"),
    // India: banks, UPI, apps (synthetic)
    Sample(text: "Dear Customer, 492017 is your OTP for login to NetBanking. Do not share it with anyone. -XYZ Bank", code: "492017"),
    Sample(text: "OTP for txn of Rs 5,000.00 at AMAZON PAY on card XX1234 is 813374. Valid for 5 mins. Do not share.", code: "813374", transaction: true),
    Sample(text: "Your OTP for UPI PIN reset is 662910. Do not share OTP with anyone.", code: "662910"),
    Sample(text: "552190 is the OTP to verify your mobile number on Swiggy. Valid for 10 mins.", code: "552190"),
    Sample(text: "Use OTP 7712 to log in to your Zomato account.", code: "7712"),
    Sample(text: "Your Flipkart login OTP is 398201. Please DO NOT share this with anyone.", code: "398201"),
    Sample(text: "INR 1,250.00 will be debited from A/c XX9876 for payment to ZEPTO. OTP: 481120. Not you? Call 18001234567", code: "481120", transaction: true),
    Sample(text: "Rs.499 debit request for e-mandate. Approve with OTP 302948 valid for 10 min.", code: "302948", transaction: true),
    Sample(text: "Aadhaar OTP is 774102 for authentication (Txn: 0123). Valid for 10 mins.", code: "774102"),
    Sample(text: "प्रिय ग्राहक, आपका ओटीपी 553201 है। इसे किसी के साथ साझा न करें।", code: "553201"),
    Sample(text: "Your IRCTC verification code is 6281 for login.", code: "6281"),
    Sample(text: "Your CRED verification code is 449120. It is valid for 30 seconds.", code: "449120"),
    // Origin-bound codes
    Sample(text: "Your Example code is 902117.\n\n@example.com #902117", code: "902117", domain: "example.com"),
    Sample(text: "747723 is your login code.\n\n@accounts.shop.co.in #747723 %pay.shop.co.in", code: "747723", domain: "accounts.shop.co.in"),
    Sample(text: "Use this code to confirm payment of ₹2,499: 120034\n\n@bank.example #120034", code: "120034", domain: "bank.example", transaction: true),
]

let negatives: [Sample] = [
    Sample(text: "Rs 2,000.00 credited to A/c XX4521 on 12-03-26. Avl Bal Rs 15,230.50", code: nil),
    Sample(text: "Your order 40213 has been shipped and will arrive on Friday.", code: nil),
    Sample(text: "Meeting moved to 10:30 tomorrow, room 4201", code: nil),
    Sample(text: "Hey, are we still on for dinner at 8?", code: nil),
    Sample(text: "Call me back on 98765 43210 when free", code: nil),
    Sample(text: "Your electricity bill of Rs 1,842 is due on 15 Mar 2026. Pay now.", code: nil),
    Sample(text: "Recharge successful! Rs 299 plan valid for 28 days. Ref 991827364", code: nil),
    Sample(text: "Happy birthday! Have a great 2026", code: nil),
    Sample(text: "Flight AI 2041 departs at 0745 from T3", code: nil),
    Sample(text: "Card ending 4421 was used for Rs 899 at SWIGGY", code: nil),
]

@Suite("CodeExtractor")
struct CodeExtractorTests {
    @Test("extracts the code", arguments: positives)
    func positive(_ sample: Sample) {
        let result = CodeExtractor.extract(from: sample.text)
        #expect(result?.code == sample.code)
        #expect(result?.domain == sample.domain)
        #expect(result?.isTransaction == sample.transaction)
    }

    @Test("returns nothing", arguments: negatives)
    func negative(_ sample: Sample) {
        #expect(CodeExtractor.extract(from: sample.text) == nil)
    }

    @Test func transactionAmountIsReported() {
        let result = CodeExtractor.extract(from: "OTP for txn of Rs 5,000.00 at SHOP is 813374")
        #expect(result?.amount == "Rs 5,000.00")
    }
}
