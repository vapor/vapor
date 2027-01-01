import HTTPTypes
import RoutingKit
import Testing
import Vapor
import VaporTesting

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@Suite("Validation Tests")
struct ValidationTests {
    @Test("Test Validate")
    func testValidate() throws {
        struct User: Validatable, Codable {
            enum Gender: String, CaseIterable, Codable {
                case male, female, other
            }

            var id: Int?
            var name: String
            var age: Int
            var gender: Gender
            var email: String?
            var pet: Pet
            var favoritePet: Pet?
            var luckyNumber: Int?
            var profilePictureURL: String?
            var preferredColors: [String]
            var isAdmin: Bool

            struct Pet: Codable {
                var name: String
                var age: Int
            }

            init(id: Int? = nil, name: String, age: Int, gender: Gender, pet: Pet, preferredColors: [String] = [], isAdmin: Bool) {
                self.id = id
                self.name = name
                self.age = age
                self.gender = gender
                self.pet = pet
                self.preferredColors = preferredColors
                self.isAdmin = isAdmin
            }

            static func validations(_ v: inout Validations) {
                // validate name is at least 5 characters and alphanumeric
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                // validate age is 18 or older
                v.add("age", as: Int.self, is: .range(18...))
                // validate gender is of type Gender
                v.add("gender", as: String.self, is: .case(of: Gender.self))
                // validate the email is valid and is not nil
                v.add("email", as: String?.self, is: !.nil && .email)
                v.add("email", as: String?.self, is: .email && !.nil)  // test other way
                // validate the email is valid or is nil
                v.add("email", as: String?.self, is: .nil || .email)
                v.add("email", as: String?.self, is: .email || .nil)  // test other way
                v.add(
                    "email",
                    as: String?.self,
                    is: .custom(
                        "Validates whether email domain is 'tanner.xyz'."
                    ) { email in
                        if let email {
                            let parts = email.split(separator: "@")
                            return parts[parts.count - 1] == "tanner.xyz"
                        }
                        return true
                    }
                )
                // validate that the lucky number is nil or is 5 or 7
                v.add("luckyNumber", as: Int?.self, is: .nil || .in(5, 7))
                // validate that the profile picture is nil or a valid URL
                v.add("profilePictureURL", as: String?.self, is: .url || .nil)
                v.add("preferredColors", as: [String].self, is: !.empty)
                // pet validations
                v.add("pet") { pet in
                    pet.add("name", as: String.self, is: .count(5...) && .characterSet(.alphanumerics + .whitespaces))
                    pet.add("age", as: Int.self, is: .range(3...))
                }
                // optional favorite pet validations
                v.add("favoritePet", required: false) { pet in
                    pet.add(
                        "name", as: String.self,
                        is: .count(5...) && .characterSet(.alphanumerics + .whitespaces)
                    )
                    pet.add("age", as: Int.self, is: .range(3...))
                }
                v.add("isAdmin", as: Bool.self)
            }
        }

        let valid = """
            {
                "name": "Tanner",
                "age": 24,
                "gender": "male",
                "email": "me@tanner.xyz",
                "luckyNumber": 5,
                "profilePictureURL": "https://foo.jpg",
                "preferredColors": ["blue"],
                "pet": {
                    "name": "Zizek",
                    "age": 3
                },
                "hobbies": [
                    {
                        "title": "Football"
                    },
                    {
                        "title": "Computer science"
                    }
                ],
                "favoritePet": null,
                "isAdmin": true
            }
            """
        #expect(throws: Never.self) {
            try User.validate(json: valid)
        }

        let validURL: URI =
            "https://tanner.xyz/user?name=Tanner&age=24&gender=male&email=me@tanner.xyz&luckyNumber=5&profilePictureURL=https://foo.jpg&preferredColors=[blue]&pet[name]=Zizek&pet[age]=3&isAdmin=true"
        #expect(throws: Never.self) {
            try User.validate(query: validURL)
        }

        let invalidUser = """
            {
                "name": "Tan!ner",
                "age": 24,
                "gender": "other",
                "email": "me@tanner.xyz",
                "luckyNumber": 5,
                "profilePictureURL": "https://foo.jpg",
                "preferredColors": ["blue"],
                "pet": {
                    "name": "Zizek",
                    "age": 3
                },
                "isAdmin": true,
                "hobbies": [
                    {
                        "title": "Football"
                    },
                    {
                        "title": "Computer science"
                    }
                ]
            }
            """

        let jsonError = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidUser)
        }
        #expect(jsonError?.description == "name contains '!' (allowed: A-Z, a-z, 0-9)")

        let invalidUserURL: URI =
            "https://tanner.xyz/user?name=Tan!ner&age=24&gender=other&email=me@tanner.xyz&luckyNumber=5&profilePictureURL=https://foo.jpg&preferredColors=[blue]&pet[name]=Zizek&pet[age]=3&isAdmin=true"
        let urlError = #expect(throws: ValidationsError.self) {
            try User.validate(query: invalidUserURL)
        }
        #expect(urlError?.description == "name contains '!' (allowed: A-Z, a-z, 0-9)")
    }

    @Test("Test In Validator Accepts Finite Collections")
    func testInValidatorAcceptsFiniteCollections() {
        expect(2, passes: .in([1, 2, 3]))
        expect(4, fails: .in([1, 2, 3]), "is not 1, 2, or 3")
        expect(2, passes: .in(1...3))
        expect(4, fails: .in(1...3), "is not 1, 2, or 3")
    }

    @Test("Test Validate International Email")
    func testValidateInternationalEmail() throws {
        struct Email: Validatable, Codable {
            var email: String?

            init(email: String) {
                self.email = email
            }

            static func validations(_ v: inout Validations) {
                // validate the international email is valid and is not nil
                v.add("email", as: String?.self, is: !.nil && .internationalEmail)
                v.add("email", as: String?.self, is: .internationalEmail && !.nil)  // test other way
            }
        }

        let valid = """
            {
                "email": "ß@tanner.xyz"
            }
            """
        #expect(throws: Never.self) {
            try Email.validate(json: valid)
        }

        // N.B.: These two checks previously asserted against a URI containing the unencoded `ß` character.
        // Such a URI is semantically incorrect (per RFC 3986) and should have been considered a bug.
        let validURL: URI = "https://tanner.xyz/email?email=%C3%9F@tanner.xyz"  // ß
        #expect(throws: Never.self) {
            try Email.validate(query: validURL)
        }

        let validURL2: URI = "https://tanner.xyz/email?email=me@%C3%9Fanner.xyz"
        #expect(throws: Never.self) {
            try Email.validate(query: validURL2)
        }

        let invalidUser = """
            {
                "email": "me@tanner@.xyz",
            }
            """
        let jsonError = #expect(throws: ValidationsError.self) {
            try Email.validate(json: invalidUser)
        }
        #expect(jsonError?.description == "email is not a valid email address, email is not a valid email address")

        let invalidUserURL: URI = "https://tanner.xyz/email?email=me@tanner@.xyz"
        let urlError = #expect(throws: ValidationsError.self) {
            try Email.validate(query: invalidUserURL)
        }
        #expect(urlError?.description == "email is not a valid email address, email is not a valid email address")
    }

    @Test("Test Validate Nested")
    func testValidateNested() throws {
        struct User: Validatable, Codable {
            var name: String
            var age: Int
            var pet: Pet

            struct Pet: Codable {
                var name: String
                var age: Int
            }

            static func validations(_ v: inout Validations) {
                // validate name is at least 5 characters and alphanumeric
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                // validate age is 18 or older
                v.add("age", as: Int.self, is: .range(18...))
                // pet validations
                v.add("pet") { pet in
                    pet.add("name", as: String.self, is: .count(5...) && .characterSet(.alphanumerics + .whitespaces))
                    pet.add("age", as: Int.self, is: .range(3...))
                }
            }
        }

        let invalidPetJSON = """
            {
                "name": "Tanner",
                "age": 24,
                "pet": {
                    "name": "Zi!zek",
                    "age": 3
                }
            }
            """
        let jsonError = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidPetJSON)
        }
        #expect(jsonError?.description == "pet name contains '!' (allowed: whitespace, A-Z, a-z, 0-9)")

        let invalidPetURL: URI = "https://tanner.xyz/user?name=Tanner&age=24&pet[name]=Zi!ek&pet[age]=3"
        let urlError = #expect(throws: ValidationsError.self) {
            try User.validate(query: invalidPetURL)
        }
        #expect(urlError?.description == "pet name contains '!' (allowed: whitespace, A-Z, a-z, 0-9)")
    }

    @Test("Test Validate Nested Each")
    func testValidateNestedEach() throws {
        struct User: Validatable {
            var name: String
            var age: Int
            var hobbies: [Hobby]
            var allergies: [Allergy]?

            struct Hobby: Codable {
                var title: String
            }

            struct Allergy: Codable {
                var title: String
            }

            static func validations(_ v: inout Validations) {
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                v.add("age", as: Int.self, is: .range(18...))
                v.add(each: "hobbies") { i, hobby in
                    hobby.add("title", as: String.self, is: .count(5...) && .characterSet(.alphanumerics + .whitespaces))
                }
                v.add("hobbies", as: [Hobby].self, is: !.empty)
                v.add(each: "allergies", required: false) { i, allergy in
                    allergy.add("title", as: String.self, is: .characterSet(.letters))
                }
            }
        }

        let invalidNestedArray = """
            {
                "name": "Tanner",
                "age": 24,
                "hobbies": [
                    {
                        "title": "Football€"
                    },
                    {
                        "title": "Co"
                    }
                ]
            }
            """
        let jsonError = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidNestedArray)
        }
        #expect(
            jsonError?.description
                == "hobbies at index 0 title contains '€' (allowed: whitespace, A-Z, a-z, 0-9) and at index 1 title is less than minimum of 5 character(s)"
        )

        let invalidNestedArray2 = """
            {
                "name": "Tanner",
                "age": 24,
                "allergies": [
                    {
                        "title": "Peanuts"
                    }
                ]
            }
            """
        let jsonError2 = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidNestedArray2)
        }
        #expect(jsonError2?.description == "hobbies is required, hobbies is required")

        let invalidNestedArray3 = """
            {
                "name": "Tanner",
                "age": 24,
                "hobbies": [
                    {
                        "title": "Football"
                    }
                ],
                "allergies": [
                    {
                        "title": "Peanuts€"
                    }
                ]
            }
            """
        let jsonError3 = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidNestedArray3)
        }
        #expect(jsonError3?.description == "allergies at index 0 title contains '€' (allowed: A-Z, a-z)")

        let validNestedArray = """
            {
                "name": "Tanner",
                "age": 24,
                "hobbies": [
                    {
                        "title": "Football"
                    }
                ],
            }
            """
        #expect(throws: Never.self) {
            try User.validate(json: validNestedArray)
        }
    }

    @Test("Test Validate Nested Each Index")
    func testValidateNestedEachIndex() throws {
        struct User: Validatable {
            var name: String
            var age: Int
            var hobbies: [Hobby]

            struct Hobby: Codable {
                var title: String
            }

            static func validations(_ v: inout Validations) {
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                v.add("age", as: Int.self, is: .range(18...))
                v.add(each: "hobbies") { i, hobby in
                    // don't validate first item
                    if i != 0 {
                        hobby.add("title", as: String.self, is: .characterSet(.alphanumerics + .whitespaces))
                    }
                }
                v.add("hobbies", as: [Hobby].self, is: !.empty)
            }
        }

        #expect(throws: Never.self) {
            try User.validate(
                json: """
                    {
                        "name": "Tanner",
                        "age": 24,
                        "hobbies": [
                            {
                                "title": "€"
                            },
                            {
                                "title": "hello"
                            }
                        ]
                    }
                    """)
        }

        let validationError = #expect(throws: ValidationsError.self) {
            try User.validate(
                json: """
                    {
                        "name": "Tanner",
                        "age": 24,
                        "hobbies": [
                            {
                                "title": "hello"
                            },
                            {
                                "title": "€"
                            }
                        ]
                    }
                    """)
        }
        #expect(validationError?.description == "hobbies at index 1 title contains '€' (allowed: whitespace, A-Z, a-z, 0-9)")
    }

    @Test("Test Catch Error")
    func testCatchError() throws {
        struct User: Validatable, Codable {
            var name: String
            var age: Int
            static func validations(_ v: inout Validations) {
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                v.add("age", as: Int.self, is: .range(18...))
            }
        }

        let invalidUser = """
            {
                "name": "Tan!ner",
                "age": 24
            }
            """
        do {
            try User.validate(json: invalidUser)
        } catch let error as ValidationsError {
            #expect(error.failures.count == 1)
            let name = error.failures[0]
            #expect(name.key.stringValue == "name")
            #expect(name.result.isFailure == true)
            #expect(name.result.failureDescription == "contains '!' (allowed: A-Z, a-z, 0-9)")
            let and = name.result as! ValidatorResults.And
            let count = and.left as! ValidatorResults.Range<Int>
            #expect(count.result == .greaterThanOrEqualToMin(5))
            let character = and.right as! ValidatorResults.CharacterSet
            #expect(character.invalidSlice == "!")
        }
    }

    @Test("Test Not Readability")
    func testNotReadability() {
        expect("vapor!🤠", fails: .ascii && .alphanumeric, "contains '🤠' (allowed: ASCII) and contains '!' (allowed: A-Z, a-z, 0-9)")
        expect("vapor", fails: !(.ascii && .alphanumeric), "contains only ASCII and contains only A-Z, a-z, 0-9")
    }

    @Test("Test ASCII")
    func testASCII() {
        expect("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", passes: .ascii)
        expect("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", fails: !.ascii, "contains only ASCII")
        expect("\n\r\t", passes: .ascii)
        expect("\n\r\t\u{129}", fails: .ascii, "contains 'ĩ' (allowed: ASCII)")
        expect(" !\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~", passes: .ascii)
        expect("ABCDEFGHIJKLMNOPQR🤠STUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", fails: .ascii, "contains '🤠' (allowed: ASCII)")
    }

    @Test("Test Collection ASCII")
    func testCollectionASCII() {
        expect(["ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"], passes: .ascii)
        expect(["ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"], fails: !.ascii, "contains only ASCII")
        expect(["\n\r\t"], passes: .ascii)
        expect(["\n\r\t", "\u{129}"], fails: .ascii, "string at index 1 contains 'ĩ' (allowed: ASCII)")
        expect([" !\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"], passes: .ascii)
        expect(
            ["ABCDEFGHIJKLMNOPQR🤠STUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"], fails: .ascii,
            "string at index 0 contains '🤠' (allowed: ASCII)")
    }

    @Test("Test Alphanumeric")
    func testAlphanumeric() {
        expect("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789", passes: .alphanumeric)
        expect(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", fails: .alphanumeric,
            "contains '+' (allowed: A-Z, a-z, 0-9)")
    }

    @Test("Test Collection Alphanumeric")
    func testCollectionAlphanumeric() {
        expect(["ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"], passes: .alphanumeric)
        expect(
            ["ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef", "ghijklmnopqrstuvwxyz0123456789+/"], fails: .alphanumeric,
            "string at index 1 contains '+' (allowed: A-Z, a-z, 0-9)")
    }

    @Test("Test Empty")
    func testEmpty() {
        expect("", passes: .empty)
        expect("something", fails: .empty, "is not empty")
        expect([Int](), passes: .empty)
        expect([Int](), fails: !.empty, "is empty")
        expect([1, 2], fails: .empty, "is not empty")
        expect([1, 2], passes: !.empty)
    }

    @Test("Test Nil")
    func testNil() {
        expect(nil as String?, passes: .nil)
        expect("vapor" as String?, fails: .nil, "is not null")
        expect("vapor" as String?, passes: !.nil)
        expect(nil as String?, fails: !.nil, "is null")
        expect(nil as Int?, passes: .nil)
        expect(nil as Int?, fails: !.nil, "is null")
        expect(0 as Int?, fails: .nil, "is not null")
        expect([] as [String]?, fails: .nil, "is not null")
        // only the outer optional counts, so `.some(nil)` is not null
        expect(nil as String??, passes: .nil)
        expect(Optional<String?>.some(nil), fails: .nil, "is not null")
    }

    @Test("Test Email")
    func testEmail() {
        expect("tanner@vapor.codes", passes: .email)
        expect("tanner@VAPOR.codes", passes: .email)
        // DNS labels are case-insensitive, including the final label.
        expect("foo@bar.COM", passes: .email)
        expect("foo@bar.CoM", passes: .email)
        expect("foo@bar.COM", fails: !.email, "is a valid email address")
        expect("tanner@vapor.codes", fails: !.email, "is a valid email address")
        expect("tanner@VAPOR.codes", fails: !.email, "is a valid email address")
        expect("tanner@vapor.codestanner@vapor.codes", fails: .email, "is not a valid email address")
        expect("tanner@vapor.codes.", fails: .email, "is not a valid email address")
        expect("tanner@@vapor.codes", fails: .email, "is not a valid email address")
        expect("@vapor.codes", fails: .email, "is not a valid email address")
        expect("tanner@codes", fails: .email, "is not a valid email address")
        expect("asdf", fails: .email, "is not a valid email address")
        expect("asdf", passes: !.email)
    }

    @Test("Test Email With Special Characters")
    func testEmailWithSpecialCharacters() {
        expect("ß@b.com", passes: .internationalEmail)
        expect("ß@b.com", fails: !.internationalEmail, "is a valid email address")
        expect("b@ß.com", passes: .internationalEmail)
        expect("b@ß.com", fails: !.internationalEmail, "is a valid email address")
    }

    @Test("Test Range")
    func testRange() {
        expect(4, passes: .range(-5...5))
        expect(4, passes: .range(..<5))
        expect(5, fails: .range(..<5), "is greater than maximum of 4")
        expect(5, passes: .range(...10))
        expect(11, fails: .range(...10), "is greater than maximum of 10")
        expect(4, fails: !.range(-5...5), "is between -5 and 5")
        expect(5, passes: .range(-5...5))
        expect(-5, passes: .range(-5...5))
        expect(6, fails: .range(-5...5), "is greater than maximum of 5")
        expect(-6, fails: .range(-5...5), "is less than minimum of -5")
        expect(.max, passes: .range(5...))
        expect(4, fails: .range(5...), "is less than minimum of 5")
        expect(-5, passes: .range(-5..<6))
        expect(-4, passes: .range(-5..<6))
        expect(5, passes: .range(-5..<6))
        expect(-6, fails: .range(-5..<6), "is less than minimum of -5")
        expect(6, fails: .range(-5..<6), "is greater than maximum of 5")
        expect(6, passes: !.range(-5..<6))
        expect(Float.nan, passes: !.range(-5..<6))
    }

    @Test("Test Count Characters")
    func testCountCharacters() {
        expect("1", passes: .count(1...6))
        expect("1", fails: !.count(1...6), "is between 1 and 6 character(s)")
        expect("123", passes: .count(1...6))
        expect("123456", passes: .count(1...6))
        expect("", fails: .count(1...6), "is less than minimum of 1 character(s)")
        expect("1234567", fails: .count(1...6), "is greater than maximum of 6 character(s)")
    }

    @Test("Test Count Items")
    func testCountItems() {
        expect([1], passes: .count(1...6))
        expect([1], fails: !.count(1...6), "is between 1 and 6 item(s)")
        expect([1], passes: .count(...1))
        expect([1], fails: .count(..<1), "is greater than maximum of 0 item(s)")
        expect([1, 2, 3], passes: .count(1...6))
        expect([1, 2, 3, 4, 5, 6], passes: .count(1...6))
        expect([Int](), fails: .count(1...6), "is less than minimum of 1 item(s)")
        expect([1, 2, 3, 4, 5, 6, 7], fails: .count(1...6), "is greater than maximum of 6 item(s)")
    }

    @Test("Test URL")
    func testURL() {
        expect("https://www.somedomain.com/somepath.png", passes: .url)
        expect("https://www.somedomain.com/somepath.png", fails: !.url, "is a valid URL")
        expect("https://www.somedomain.com/", passes: .url)
        expect("file:///Users/vapor/rocks/somePath.png", passes: .url)
        expect("www.somedomain.com/", fails: .url, "is an invalid URL")
        expect("bananas", fails: .url, "is an invalid URL")
        expect("bananas", passes: !.url)
    }

    @Test("Test Valid")
    func testValid() {
        expect("some random string", passes: .valid)
        expect(true, passes: .valid)
        expect("123", passes: .valid)
        expect([1, 2, 3], passes: .valid)
        expect(Date.init(), passes: .valid)
        expect("some random string", fails: !.valid, "is valid")
        expect(true, fails: !.valid, "is valid")
        expect("123", fails: !.valid, "is valid")
    }

    @Test("Test Pattern")
    func testPattern() {
        expect("this are not numbers", fails: .pattern("^[0-9]*$"), "is not a valid pattern ^[0-9]*$")
        expect("12345", passes: .pattern("^[0-9]*$"))
    }

    @Test("Test Preexisting ValidatorResult Is Included")
    func testPreexistingValidatorResultIsIncluded() throws {
        struct CustomValidatorResult: ValidatorResult {
            var isFailure: Bool {
                true
            }
            var successDescription: String? {
                nil
            }
            var failureDescription: String? {
                "custom description"
            }
        }
        var validations = Validations()
        validations.add("key", result: CustomValidatorResult())
        let error = try validations.validate(json: "{}").error
        #expect(error?.description == "key custom description")
    }

    @Test("Test Double Negation Is Avoided")
    func testDoubleNegationIsAvoided() throws {
        var validations = Validations()
        validations.add("key", as: String.self, is: !.empty)
        let error = try validations.validate(json: #"{"key": ""}"#).error
        #expect(error?.description == "key is empty")
    }

    @Test("Test Case Of")
    func testCaseOf() {
        enum StringEnumType: String, CaseIterable {
            case case1, case2
            case case3 = "CASE3"
        }
        expect("case1", passes: .case(of: StringEnumType.self))
        expect("case2", passes: .case(of: StringEnumType.self))
        expect("case1", fails: !.case(of: StringEnumType.self), "is case1, case2, or CASE3")
        expect("case3", fails: .case(of: StringEnumType.self), "is not case1, case2, or CASE3")

        enum IntEnumType: Int, CaseIterable {
            case case1 = 1
            case case2 = 2
        }
        expect(1, passes: .case(of: IntEnumType.self))
        expect(2, passes: .case(of: IntEnumType.self))
        expect(1, fails: !.case(of: IntEnumType.self), "is 1 or 2")
        expect(3, fails: .case(of: IntEnumType.self), "is not 1 or 2")

        enum SingleCaseEnum: String, CaseIterable {
            case case1 = "CASE1"
        }
        expect("CASE1", passes: .case(of: SingleCaseEnum.self))
        expect("CASE1", fails: !.case(of: SingleCaseEnum.self), "is CASE1")
        expect("CASE2", fails: .case(of: SingleCaseEnum.self), "is not CASE1")
    }

    @Test("Test Custom Response Middleware")
    func testCustomResponseMiddleware() async throws {
        // Test item
        struct User: Validatable {
            let name: String
            let age: Int

            static func validations(_ v: inout Validations) {
                // validate name is at least 5 characters and alphanumeric
                v.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                // validate age is 18 or older
                v.add("age", as: Int.self, is: .range(18...))
            }
        }

        try await withApp { app in
            // Converts validation errors to a custom response.
            final class ValidationErrorMiddleware: Middleware {
                // Defines the format of the custom error response.
                struct ErrorResponse: Content {
                    var errors: [String]
                }

                func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
                    do {
                        return try await next.respond(to: request)
                    } catch {
                        // Check to see if this is a validation error.
                        if let validationError = error as? ValidationsError {
                            // Convert each failed ValidatorResults to a String
                            // for the sake of this example.
                            let errorMessages = validationError.failures.map { failure -> String in
                                let reason: String
                                // The failure result will be one of the ValidatorResults subtypes.
                                //
                                // Each validator extends ValidatorResults with a nested type.
                                // For example, the .email validator's result type is:
                                //
                                //      struct ValidatorResults.Email {
                                //          let isValidEmail: Bool
                                //      }
                                //
                                // You can handle as many or as few of these types as you want.
                                // Vapor and third party packages may add additional types.
                                // This switch is only handling two cases as an example.
                                //
                                // If you want to localize your validation failures, this is a
                                // good place to do it.
                                switch failure.result {
                                case is ValidatorResults.Missing:
                                    reason = "is required"
                                case let error as ValidatorResults.TypeMismatch:
                                    reason = "is not \(error.type)"
                                default:
                                    reason = "unknown"
                                }
                                return "\(failure.key) \(reason)"
                            }
                            // Create the 400 response and encode the custom error content.
                            var response = Response(status: .badRequest)
                            try response.content.encode(ErrorResponse(errors: errorMessages))
                            return response
                        } else {
                            // This isn't a validation error, rethrow it and let
                            // ErrorMiddleware handle it.
                            throw error
                        }
                    }
                }
            }
            app.middleware.use(ValidationErrorMiddleware())

            app.post("users") { req -> HTTPResponse.Status in
                try await User.validate(content: req)
                return .ok
            }

            // Test that the custom validation error middleware is working.
            try await app.testing { client in
                let res = try await client.post("users") { req in
                    try req.content.encode([
                        "name": "Vapor",
                        "age": "asdf",
                    ])
                }
                #expect(res.status == .badRequest)
                let content = try await res.content.decode(ValidationErrorMiddleware.ErrorResponse.self)
                #expect(content.errors.count == 1)
            }
        }
    }

    @Test("Test Validate Null When Not Required")
    func testValidateNullWhenNotRequired() throws {
        struct Site: Validatable, Codable {
            var url: String?
            var number: Int?
            var name: String?

            static func validations(_ v: inout Validations) {
                v.add("url", as: String.self, is: .url, required: false)
                v.add("number", as: Int.self, required: false)
                v.add("name", as: String.self, required: false)
            }
        }

        let valid = """
            {
                "url": null
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid)
        }

        let valid2 = """
            {
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid2)
        }

        let valid3 = """
            {
                "name": "Tim"
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid3)
        }

        let valid4 = """
            {
                "name": null
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid4)
        }

        let valid5 = """
            {
                "number": 3
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid5)
        }

        let valid6 = """
            {
                "number": null
            }
            """
        #expect(throws: Never.self) {
            try Site.validate(json: valid6)
        }

        let invalid1 = """
            {
                "number": "Tim"
            }
            """

        do {
            try Site.validate(json: invalid1)
        } catch let error as ValidationsError {
            #expect(error.failures.count == 1)
            let name = error.failures[0]
            #expect(name.key.stringValue == "number")
            #expect(name.result.isFailure == true)
            #expect(name.result.failureDescription == "is not a(n) Int")
        }

        let invalid2 = """
            {
                "name": 3
            }
            """
        do {
            try Site.validate(json: invalid2)
        } catch let error as ValidationsError {
            #expect(error.failures.count == 1)
            let name = error.failures[0]
            #expect(name.key.stringValue == "name")
            #expect(name.result.isFailure == true)
            #expect(name.result.failureDescription == "is not a(n) String")
        }
    }

    @Test("Test Custom Validator")
    func testCustomValidator() {
        let value = "test123"
        let validationDescription = "test \'\(value)'"

        // These tests are used to make sure that the custom validator pass and fail correctly.
        expect(
            value,
            fails: !.custom(validationDescription) { x in
                return x == value
            },
            "is successfully validated for custom validation '\(validationDescription)'."
        )
        expect(
            value,
            passes: !.custom(validationDescription) { x in
                return x != value
            }
        )
        expect(
            value,
            fails: .custom(validationDescription) { x in
                return x != value
            },
            "is not successfully validated for custom validation '\(validationDescription)'."
        )
        expect(
            value,
            passes: .custom(validationDescription) { x in
                return x == value
            }
        )
    }

    @Test("Test Custom Failure Descriptions")
    func testCustomFailureDescriptions() throws {
        struct User: Validatable {
            var name: String
            var age: Int
            var hobbies: [Hobby]

            struct Hobby: Codable {
                var title: String
            }

            static func validations(_ v: inout Validations) {
                struct CustomValidatorResult: ValidatorResult {
                    var isFailure: Bool {
                        true
                    }
                    var successDescription: String? {
                        nil
                    }
                    var failureDescription: String? {
                        "custom description"
                    }
                }

                v.add("key", result: CustomValidatorResult(), customFailureDescription: "Something went wrong with the provided data")
                v.add("name", as: String.self, is: .count(5...) && !.alphanumeric, customFailureDescription: "The provided name is invalid")
                v.add(each: "hobbies", customFailureDescription: "A provided hobby value was not alphanumeric") { i, hobby in
                    hobby.add("title", as: String.self, is: .count(5...) && .characterSet(.alphanumerics + .whitespaces))
                }
                v.add("hobbies", customFailureDescription: "A provided hobby value was empty") { hobby in
                    hobby.add("title", as: String.self, is: !.empty)
                }
            }
        }

        let invalidNestedArray = """
            {
                "name": "Andre",
                "age": 26,
                "hobbies": [
                    {
                        "title": "Running€"
                    },
                    {
                        "title": "Co"
                    },
                    {
                        "title": ""
                    }
                ]
            }
            """
        let error = #expect(throws: ValidationsError.self) {
            try User.validate(json: invalidNestedArray)
        }
        #expect(
            error?.description
                == "Something went wrong with the provided data, The provided name is invalid, A provided hobby value was not alphanumeric, A provided hobby value was empty"
        )
    }

    @Test("Decode Content with opt-in validation", .bug("https://github.com/vapor/vapor/issues/2673"))
    func testDecodeContentValidateOption() async throws {
        struct CreateUser: Content, Validatable, Equatable {
            var name: String
            var age: Int
            var didRunAfterDecode: Bool?

            static func validations(_ validations: inout Validations) {
                validations.add("name", as: String.self, is: .count(5...) && .alphanumeric)
                validations.add("age", as: Int.self, is: .range(18...))
            }

            mutating func afterDecode() throws {
                self.didRunAfterDecode = true
            }
        }

        // Valid payload succeeds and runs afterDecode()
        var validRequest = Request(collectedBody: Data(#"{"name":"Vapor","age":21}"#.utf8))
        validRequest.headers.contentType = .json
        let validUser = try await validRequest.content.decode(CreateUser.self, validate: true)
        #expect(validUser == CreateUser(name: "Vapor", age: 21, didRunAfterDecode: true))

        // Invalid payload throws ValidationsError
        var invalidRequest = Request(collectedBody: Data(#"{"name":"abc","age":10}"#.utf8))
        invalidRequest.headers.contentType = .json
        let error = await #expect(throws: ValidationsError.self) {
            _ = try await invalidRequest.content.decode(CreateUser.self, validate: true)
        }
        #expect(error?.failures.count == 2)
        #expect(error?.description.contains("name is less than minimum of 5 character(s)") == true)
        #expect(error?.description.contains("age is less than minimum of 18") == true)

        // validate: false skips validation and still runs afterDecode()
        var skippedRequest = Request(collectedBody: Data(#"{"name":"abc","age":10}"#.utf8))
        skippedRequest.headers.contentType = .json
        let skippedUser = try await skippedRequest.content.decode(CreateUser.self, validate: false)
        #expect(skippedUser == CreateUser(name: "abc", age: 10, didRunAfterDecode: true))

        // Existing decode(_:) overload without validate: stays unambiguous and skips validation
        var defaultRequest = Request(collectedBody: Data(#"{"name":"abc","age":10}"#.utf8))
        defaultRequest.headers.contentType = .json
        let defaultUser = try await defaultRequest.content.decode(CreateUser.self)
        #expect(defaultUser == CreateUser(name: "abc", age: 10, didRunAfterDecode: true))

        // Route integration returns HTTP 400 Bad Request on validation failure
        try await withApp { app in
            app.post("users") { req async throws -> HTTPResponse.Status in
                _ = try await req.content.decode(CreateUser.self, validate: true)
                return .created
            }

            try await app.testing { client in
                let badRes = try await client.post("/users") { req in
                    req.headers.contentType = .json
                    req.body = .init(data: Data(#"{"name":"ab","age":12}"#.utf8))
                }
                #expect(badRes.status == .badRequest)
                #expect(try await badRes.body.requireString().contains("name"))

                let okRes = try await client.post("/users") { req in
                    req.headers.contentType = .json
                    req.body = .init(data: Data(#"{"name":"Vapor","age":21}"#.utf8))
                }
                #expect(okRes.status == .created)
            }
        }
    }

    @Test("Validation failure prevents afterDecode from running", .bug("https://github.com/vapor/vapor/issues/2673"))
    func testValidationFailureSkipsAfterDecode() async throws {
        struct ThrowingAfterDecode: Content, Validatable {
            struct AfterDecodeCalled: Error {}

            var name: String

            static func validations(_ validations: inout Validations) {
                validations.add("name", as: String.self, is: .count(5...))
            }

            mutating func afterDecode() throws {
                throw AfterDecodeCalled()
            }
        }

        var invalidRequest = Request(collectedBody: Data(#"{"name":"a"}"#.utf8))
        invalidRequest.headers.contentType = .json
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidRequest.content.decode(ThrowingAfterDecode.self, validate: true)
        }

        var validRequest = Request(collectedBody: Data(#"{"name":"Vapor"}"#.utf8))
        validRequest.headers.contentType = .json
        await #expect(throws: ThrowingAfterDecode.AfterDecodeCalled.self) {
            _ = try await validRequest.content.decode(ThrowingAfterDecode.self, validate: true)
        }

        struct ThrowingInit: Content, Validatable {
            struct InitCalled: Error {}

            var name: String

            init(from decoder: any Decoder) throws {
                throw InitCalled()
            }

            static func validations(_ validations: inout Validations) {
                validations.add("name", as: String.self, is: .count(5...))
            }
        }

        var invalidInitRequest = Request(collectedBody: Data(#"{"name":"a"}"#.utf8))
        invalidInitRequest.headers.contentType = .json
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidInitRequest.content.decode(ThrowingInit.self, validate: true)
        }

        var validInitRequest = Request(collectedBody: Data(#"{"name":"Vapor"}"#.utf8))
        validInitRequest.headers.contentType = .json
        await #expect(throws: ThrowingInit.InitCalled.self) {
            _ = try await validInitRequest.content.decode(ThrowingInit.self, validate: true)
        }
    }

    @Test("Decode Decodable and Validatable with opt-in validation", .bug("https://github.com/vapor/vapor/issues/2673"))
    func testDecodeDecodableValidateOption() async throws {
        struct Payload: Decodable, Validatable, Equatable {
            var code: String

            static func validations(_ validations: inout Validations) {
                validations.add("code", as: String.self, is: .count(3...5))
            }
        }

        var validRequest = Request(collectedBody: Data(#"{"code":"ABC"}"#.utf8))
        validRequest.headers.contentType = .json
        let payload = try await validRequest.content.decode(Payload.self, validate: true)
        #expect(payload == Payload(code: "ABC"))

        var invalidRequest = Request(collectedBody: Data(#"{"code":"A"}"#.utf8))
        invalidRequest.headers.contentType = .json
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidRequest.content.decode(Payload.self, validate: true)
        }

        var skippedRequest = Request(collectedBody: Data(#"{"code":"A"}"#.utf8))
        skippedRequest.headers.contentType = .json
        let skipped = try await skippedRequest.content.decode(Payload.self, validate: false)
        #expect(skipped == Payload(code: "A"))
    }

    @Test("Decode with explicit media type, custom decoder, and userInfo", .bug("https://github.com/vapor/vapor/issues/2673"))
    func testDecodeWithMediaTypeAndCustomDecoderValidate() async throws {
        struct CustomItem: Content, Validatable, Equatable {
            static let customKey = CodingUserInfoKey(rawValue: "codes.vapor.test.customKey")!

            var firstName: String
            var marker: String?

            enum CodingKeys: String, CodingKey {
                case firstName
            }

            init(firstName: String, marker: String? = nil) {
                self.firstName = firstName
                self.marker = marker
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.firstName = try container.decode(String.self, forKey: .firstName)
                self.marker = decoder.userInfo[Self.customKey] as? String
            }

            static func validations(_ validations: inout Validations) {
                validations.add("firstName", as: String.self, is: .count(3...))
            }
        }

        // Explicit media type (no Content-Type header set)
        let explicitRequest = Request(collectedBody: Data(#"{"firstName":"Vapor"}"#.utf8))
        let explicitItem = try await explicitRequest.content.decode(CustomItem.self, as: .json, validate: true)
        #expect(explicitItem == CustomItem(firstName: "Vapor", marker: nil))

        let invalidExplicitRequest = Request(collectedBody: Data(#"{"firstName":"V"}"#.utf8))
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidExplicitRequest.content.decode(CustomItem.self, as: .json, validate: true)
        }

        // Custom JSONDecoder preserving keyDecodingStrategy and userInfo
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.userInfo[CustomItem.customKey] = "kept"

        let customRequest = Request(collectedBody: Data(#"{"first_name":"Vapor"}"#.utf8))
        let customItem = try await customRequest.content.decode(CustomItem.self, using: decoder, validate: true)
        #expect(customItem == CustomItem(firstName: "Vapor", marker: "kept"))

        let invalidCustomRequest = Request(collectedBody: Data(#"{"first_name":"V"}"#.utf8))
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidCustomRequest.content.decode(CustomItem.self, using: decoder, validate: true)
        }

        // URL-encoded form decoding with validate: true
        struct FormPayload: Content, Validatable, Equatable {
            var username: String

            static func validations(_ validations: inout Validations) {
                validations.add("username", as: String.self, is: .count(4...))
            }
        }

        var validForm = Request(collectedBody: Data("username=vapor".utf8))
        validForm.headers.contentType = .urlEncodedForm
        let formResult = try await validForm.content.decode(FormPayload.self, as: .urlEncodedForm, validate: true)
        #expect(formResult == FormPayload(username: "vapor"))

        var invalidForm = Request(collectedBody: Data("username=va".utf8))
        invalidForm.headers.contentType = .urlEncodedForm
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidForm.content.decode(FormPayload.self, as: .urlEncodedForm, validate: true)
        }

        #if Multipart
        let boundary = "vapor-test-boundary"
        let mediaType = HTTPMediaType(type: "multipart", subType: "form-data", parameters: ["boundary": boundary])
        let validMultipartBody = "--\(boundary)\r\nContent-Disposition: form-data; name=\"username\"\r\n\r\nvapor\r\n--\(boundary)--\r\n"
        var validMultipart = Request(collectedBody: Data(validMultipartBody.utf8))
        validMultipart.headers.contentType = mediaType
        let multipartResult = try await validMultipart.content.decode(FormPayload.self, as: .formData, validate: true)
        #expect(multipartResult == FormPayload(username: "vapor"))

        let invalidMultipartBody = "--\(boundary)\r\nContent-Disposition: form-data; name=\"username\"\r\n\r\nva\r\n--\(boundary)--\r\n"
        var invalidMultipart = Request(collectedBody: Data(invalidMultipartBody.utf8))
        invalidMultipart.headers.contentType = mediaType
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidMultipart.content.decode(FormPayload.self, as: .formData, validate: true)
        }
        #endif
    }

    @Test("Decode URL query with opt-in validation", .bug("https://github.com/vapor/vapor/issues/2673"))
    func testDecodeQueryValidateOption() throws {
        struct SearchQuery: Content, Validatable, Equatable {
            var term: String
            var didRunAfterDecode: Bool?

            static func validations(_ validations: inout Validations) {
                validations.add("term", as: String.self, is: .count(3...))
            }

            mutating func afterDecode() throws {
                self.didRunAfterDecode = true
            }
        }

        struct RawQuery: Decodable, Validatable, Equatable {
            var page: Int

            static func validations(_ validations: inout Validations) {
                validations.add("page", as: Int.self, is: .range(1...))
            }
        }

        let validReq = Request(url: "/search?term=vapor&page=2")
        #expect(try validReq.query.decode(SearchQuery.self, validate: true) == SearchQuery(term: "vapor", didRunAfterDecode: true))
        #expect(try validReq.query.decode(RawQuery.self, validate: true) == RawQuery(page: 2))
        #expect(
            try validReq.query.decode(SearchQuery.self, using: URLEncodedFormDecoder(), validate: true)
                == SearchQuery(term: "vapor", didRunAfterDecode: true)
        )
        #expect(try validReq.query.decode(RawQuery.self, using: URLEncodedFormDecoder(), validate: true) == RawQuery(page: 2))

        let invalidReq = Request(url: "/search?term=va&page=0")
        #expect(throws: ValidationsError.self) {
            _ = try invalidReq.query.decode(SearchQuery.self, validate: true)
        }
        #expect(throws: ValidationsError.self) {
            _ = try invalidReq.query.decode(RawQuery.self, validate: true)
        }
        #expect(throws: ValidationsError.self) {
            _ = try invalidReq.query.decode(SearchQuery.self, using: URLEncodedFormDecoder(), validate: true)
        }
        #expect(throws: ValidationsError.self) {
            _ = try invalidReq.query.decode(RawQuery.self, using: URLEncodedFormDecoder(), validate: true)
        }
        #expect(try invalidReq.query.decode(SearchQuery.self, validate: false) == SearchQuery(term: "va", didRunAfterDecode: true))
        #expect(try invalidReq.query.decode(RawQuery.self, validate: false) == RawQuery(page: 0))
    }

    @Test(
        "Decode streaming Request, Response, and ClientResponse bodies with opt-in validation",
        .bug("https://github.com/vapor/vapor/issues/2673")
    )
    func testDecodeStreamingBodiesWithValidate() async throws {
        struct Item: Content, Validatable, Equatable {
            var name: String

            static func validations(_ validations: inout Validations) {
                validations.add("name", as: String.self, is: .count(3...))
            }
        }

        // Streaming Request
        try await withApp { app in
            app.post("items") { req async throws -> String in
                let item = try await req.content.decode(Item.self, validate: true)
                return item.name
            }

            try await app.testing(.running) { client in
                let okRes = try await client.post("/items") { req in
                    req.headers.contentType = .json
                    req.body = .init(data: Data(#"{"name":"Vapor"}"#.utf8))
                }
                #expect(okRes.status == .ok)
                #expect(try await okRes.body.requireString() == "Vapor")

                let badRes = try await client.post("/items") { req in
                    req.headers.contentType = .json
                    req.body = .init(data: Data(#"{"name":"v"}"#.utf8))
                }
                #expect(badRes.status == .badRequest)
            }
        }

        // Response (buffered) and ClientResponse (streaming) bodies
        let response = Response(
            headers: [.contentType: "application/json"],
            body: .init(data: Data(#"{"name":"Vapor"}"#.utf8))
        )
        let decodedResponse = try await response.content.decode(Item.self, validate: true)
        #expect(decodedResponse == Item(name: "Vapor"))

        let clientResponse = ClientResponse(
            headers: [.contentType: "application/json"],
            body: .init(stream: { writer in
                try await writer.write(#"{"name":"#)
                try await writer.write(#""Vapor"}"#)
            })
        )
        let decodedClientResponse = try await clientResponse.content.decode(Item.self, validate: true)
        #expect(decodedClientResponse == Item(name: "Vapor"))

        let invalidClientResponse = ClientResponse(
            headers: [.contentType: "application/json"],
            body: .init(stream: { writer in
                try await writer.write(#"{"name":"v"}"#)
            })
        )
        await #expect(throws: ValidationsError.self) {
            _ = try await invalidClientResponse.content.decode(Item.self, validate: true)
        }
    }
}

private func expect<T>(
    _ data: T,
    fails validator: Validator<T>,
    _ description: String,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let result = validator.validate(data)
    let comment = Comment(stringLiteral: result.failureDescription ?? "n/a")
    #expect(result.isFailure, comment, sourceLocation: sourceLocation)
    #expect(description == result.failureDescription ?? "n/a", sourceLocation: sourceLocation)
}

private func expect<T>(
    _ data: T,
    passes validator: Validator<T>,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let result = validator.validate(data)
    let comment = Comment(stringLiteral: result.failureDescription ?? "n/a")
    #expect(!result.isFailure, comment, sourceLocation: sourceLocation)
}
