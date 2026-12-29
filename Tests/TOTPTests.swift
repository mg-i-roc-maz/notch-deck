import Foundation

/// Check the one-time codes against the RFC 6238 test values before building.
func testTOTP() {
    let totp = TOTP("otpauth://totp/test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8")!
    precondition(totp.code(at: Date(timeIntervalSince1970: 59)) == "94287082")
    precondition(totp.code(at: Date(timeIntervalSince1970: 1111111109)) == "07081804")
    precondition(TOTP("gezd gnbv gy3t qojq gezd gnbv gy3t qojq")!.code(at: Date(timeIntervalSince1970: 59)) == "287082")
    let sha256 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA"
    precondition(TOTP("otpauth://totp/t?secret=\(sha256)&digits=8&algorithm=SHA256")!.code(at: Date(timeIntervalSince1970: 59)) == "46119246")
    let sha512 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA"
    precondition(TOTP("otpauth://totp/t?secret=\(sha512)&digits=8&algorithm=sha512")!.code(at: Date(timeIntervalSince1970: 59)) == "90693936")
    precondition(TOTP("otpauth://totp/t?secret=\(sha256)&algorithm=MD5") == nil)
    print("TOTP ok")
}
