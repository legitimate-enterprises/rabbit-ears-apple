import Foundation

/// Self-signed certificates shaped as a server's (CN "Rabbit Ears", CA, no subject
/// alternative name), with the pin Go's RawSubjectPublicKeyInfo gives each, and
/// their private keys as PKCS #12 under the password "test".
enum TLSFixture: CaseIterable {
    case p521, rsa2048

    var certificate: Data {
        let pem = self == .p521 ? Self.p521PEM : Self.rsaPEM
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        return Data(base64Encoded: body)!
    }

    var pin: String {
        self == .p521
            ? "2afbf542ce91cd4f7039993358a3a68fe95b7488999d3fd6c8f6825cdc79d0cb"
            : "c065297cf97579fbfed9529ea3bc7b54b0f7b090033e3d537508ad5dd4d33725"
    }

    var pkcs12: Data { Data(base64Encoded: self == .p521 ? Self.p521P12 : Self.rsaP12)! }

    private static let p521PEM = """
        -----BEGIN CERTIFICATE-----
        MIIB+jCCAVugAwIBAgIUEvLx+RkXvQxQCpi3MI/bFuNK73EwCgYIKoZIzj0EAwQw
        FjEUMBIGA1UEAwwLUmFiYml0IEVhcnMwIBcNMjYxMjA3MTkwMzU2WhgPMjEyNjEx
        MTMxOTAzNTZaMBYxFDASBgNVBAMMC1JhYmJpdCBFYXJzMIGbMBAGByqGSM49AgEG
        BSuBBAAjA4GGAAQBaMuc/++84WSIXtaBLEAkOUipJKP3zdYbpbGinbRN+QvYuzO0
        Eg34XvLn6P4RR63R9Z2Jtse+01fnFFSsQ8prQZoA/jL1O9juzICygOhB6uRXVt1I
        SvHOA/wpH3ekXeUHAf4hU34riC0zFTgQce8TkVSog/Tk8zDecblGT7C6ticq/HOj
        QjBAMB0GA1UdDgQWBBQrvNM0J98ly4mM21ZLwRt+IUwzcDAPBgNVHRMBAf8EBTAD
        AQH/MA4GA1UdDwEB/wQEAwIChDAKBggqhkjOPQQDBAOBjAAwgYgCQgFftDatFmvB
        sWSi4iJ2Grr9FP6TtLilxq+O04BZxHmSYaTYcnMUQMEItnJYfBPu9W27qykCez0f
        WyxQksbsK9a0UAJCAfXzqpYgz5r+R/5rit0KvrdJALVEYn8XrfCa55t00+9yZYo5
        OXV4yNu7j51ScI6oHudRak3NYhGYvjzUb3K9USZS
        -----END CERTIFICATE-----
        """
    private static let rsaPEM = """
        -----BEGIN CERTIFICATE-----
        MIIC/jCCAeagAwIBAgIUfwVvY/qEnDIKq5uZN0EAuX5/jNIwDQYJKoZIhvcNAQEL
        BQAwFjEUMBIGA1UEAwwLUmFiYml0IEVhcnMwIBcNMjYxMjA3MTkwMzU2WhgPMjEy
        NjExMTMxOTAzNTZaMBYxFDASBgNVBAMMC1JhYmJpdCBFYXJzMIIBIjANBgkqhkiG
        9w0BAQEFAAOCAQ8AMIIBCgKCAQEA7n5w9Apxj/xUSWtv7yrf9azZuWJz1/F8fIcY
        AQUw6nqQJAUQcXBl4TC6FJl9RbdCHOftzEryndkHJtQmefY9u6C0PQXWyFkRtXAZ
        yoMF6PpGpymhAIe42HMRv1WWE9l0KAND4/0gBW0uTaJ5ChzesDQ5qXzCYCJnfA9m
        jIfRRDGoS2StyPUx7tCxSSeld3sXuNJJhXfpxveuSqF4glEY64vo8cOJxONcH/EY
        yP8NP1kqI2Xgmls2z/rYQJmq13oEqeacnHFO4XRfpqINnMEWGjERHVtjmXFiAfD0
        Qhgx7xFf1Wr7a+9M3RBIZcn+fYWfO/SWwB7PpdxhH9jc8LFtgQIDAQABo0IwQDAd
        BgNVHQ4EFgQUbE0uMAgP+fdcQfzdGxvQCFnvf/gwDwYDVR0TAQH/BAUwAwEB/zAO
        BgNVHQ8BAf8EBAMCAqQwDQYJKoZIhvcNAQELBQADggEBACDjIlFHB6ia6gTEing3
        JjriWTDyPg6dwZgI92pH96adBYgk5ZKQNQLFmBgZ4KlTrYXtxvLwdZjjLAYw9MKl
        nLxQf3s9JIBcQ4DQgN/wKyb+bBo7jTL6yfM43En85HZanyYlnIu7i469RWJ+ggl8
        XNZWDw+hqHh2b2gvcRcvRNWjb3/V2nttoQQbIZYA/ZYdKluLdouusgFmN4hl+VjF
        r0BP9zU6MIj8ZawYCMuh2SnclfKAi9S70O21lGpshSN3tg9wwZmIukES+03PvsfP
        tFtRZuJhOKxUEf9MYvm/A9UwurLNalxpwEbxcjBmIWrkgwKaVgeZAGi9D8un+DqG
        YSs=
        -----END CERTIFICATE-----
        """
    private static let p521P12 = """
        MIIFFwIBAzCCBMUGCSqGSIb3DQEHAaCCBLYEggSyMIIErjCCAuoGCSqGSIb3DQEHBqCCAtswggLXAgEAMIIC0AYJKoZIhvcNAQcB
        MF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBAg//F8YqU3E/8/9VzLznmwAgIIADAMBggqhkiG9w0CCQUAMB0GCWCGSAFl
        AwQBKgQQ9unpZuhUzrC4I0vG4XWRgoCCAmBBCc3rV4KEfW7ZvuFVuuctZ+FKg7Yn6GrQML23OmQpP6bxKzV7KiaUf2foRQbrIeGN
        Essk569Yvz1zr25hohn8Ffv0h0R+0UX2DswKEmcSveTklnsWtwtqfmKj8Od4xNN+5SCjX1MHDDcPvlHh4hni9J3avK3VkjMM51lb
        /ks4hR6gmbL7W1/SAq4lVxJLCNW7bunvUWdXNkOMuGUGE4JXu0zEJ1Cxggbs1bqS893Trh3LvGE+x+kPPP3vXrACfBObJOKCeCDa
        zvRTIB9p/W+10xrzSsEEYUnxqUU/BymMkfNDyFvI4pw+yTVM7kzNcZG7KXCLdbembaiuMzUB5CTH9mTXxH4eO0yvlACskzWlu2Tn
        TLx6IpXZ0sPxhugJkOym6CdkZpN5bO46V9MKM5atbYGV+gImuF9ueTHA1KciSqQA981Bu7DpObAvCAuBBqZ5ebLZY7RACutLDfaJ
        EcKSnMcnrLzlNSw4TwvHZtBG9977YVWVAtrP86b/+IsjywQfPKerQ1sX+LuewVIVLRSRObQ452AWMLIuICTmn0MJz4OQlROYkEO6
        QmtoWtC+yNZY4S8Ldi9z0NxSUdTytY1bkYP8DjRYXNmSTLQFYLT/z9RuVJOXrPIwTn7406+dYL+VHyf+cmC0ROEIa/Z6V6j/+Uu6
        2cN9uNQBpzhXK4kP54fD4jgJZBLLxygQf6qI8RzBTR/lzX7WM0XlwQo0NloehCOGxGy+wINGMQ8edv9vJOFNQMpdBtG9KSF20tLn
        3PUUbgVW4Y0p3gV60wg02ExVmjiz4D4Z8t0DuEVSDPiuWDCCAbwGCSqGSIb3DQEHAaCCAa0EggGpMIIBpTCCAaEGCyqGSIb3DQEM
        CgECoIIBaTCCAWUwXwYJKoZIhvcNAQUNMFIwMQYJKoZIhvcNAQUMMCQEEMRM0FmTOWeR/krFQDuoEx8CAggAMAwGCCqGSIb3DQIJ
        BQAwHQYJYIZIAWUDBAEqBBDH+NaAUk8nLoSq4B/RO+kvBIIBAKmuGRU0O6/3mQN1FEUlPtk1U2gA1PBpqnZbkhyI2tCRRfgHzGKQ
        IRKeV5uhQcgJai4ScCTuyY6gvYXfcUw6astfDB2Jt0HIBEE61b4kN6j0kCJk3gHhgyOmdKXHmucfwJB3I8sPWvmzeRgdfkVtRaQ4
        y0OIrEyuPq+XhkxvVVpC7BIyKefDsnbvoRPVhk5jZVziWP2hSAOdGj7seXRzsc+HsT8ZEiAkcH2y5YP7MuM4x+Ive75ntjILOca9
        wtpRrrvjhx6YNNNgtKKFY+AyY24buHmPg239uZkEKn+WICXyqHVDcoNd5YMCvLUxBJ9xCI2ZmTPu/Z7QVbc1MkIRubkxJTAjBgkq
        hkiG9w0BCRUxFgQUoL7NVSlpcqlGPxy+ThMVT25BPrgwSTAxMA0GCWCGSAFlAwQCAQUABCC5BGGI4MtG/tLT8esaH2oRhdzno7In
        JH7PiJj9OMSYOQQQ8qonJrFlRfEhfn0G0nT13wICCAA=
        """.replacingOccurrences(of: "\n", with: "")
    private static let rsaP12 = """
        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
        """.replacingOccurrences(of: "\n", with: "")
}
