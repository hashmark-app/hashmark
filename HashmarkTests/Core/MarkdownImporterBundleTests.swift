import XCTest
@testable import HashmarkCore

final class MarkdownImporterBundleTests: XCTestCase {

    private var importerDir: URL {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot: URL
        if testFile.pathComponents.contains("HashmarkTests") {
            repoRoot = testFile
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        } else {
            repoRoot = testFile
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/HashmarkCore")
                .resolvingSymlinksInPath()
                .deletingLastPathComponent()
        }
        return repoRoot.appendingPathComponent("HashmarkMarkdownImporter")
    }

    // MARK: - schema.xml

    func testSchemaDeclaresAllCustomAttributes() throws {
        let schemaURL = importerDir
            .appendingPathComponent("Resources")
            .appendingPathComponent("schema.xml")
        let data = try Data(contentsOf: schemaURL)
        let xml = try XMLDocument(data: data)

        let customKeyNames: [String] = [
            SpotlightMetadata.kindKeyName,
            SpotlightMetadata.schemaKeyName,
            SpotlightMetadata.sourceKeyName,
            SpotlightMetadata.lastSourceKeyName,
            SpotlightMetadata.confidenceKeyName,
            SpotlightMetadata.skillKeyName,
            SpotlightMetadata.enabledKeyName,
        ]

        let attrNodes = try xml.nodes(forXPath: "//attribute")
        var declaredNames: [String: String] = [:]
        for node in attrNodes {
            guard let element = node as? XMLElement,
                  let name = element.attribute(forName: "name")?.stringValue,
                  let type = element.attribute(forName: "type")?.stringValue else { continue }
            declaredNames[name] = type
        }

        for keyName in customKeyNames {
            XCTAssertNotNil(declaredNames[keyName], "schema.xml must declare \(keyName)")
        }

        let expectedTypes: [String: String] = [
            SpotlightMetadata.kindKeyName: "CFString",
            SpotlightMetadata.skillKeyName: "CFString",
            SpotlightMetadata.confidenceKeyName: "CFString",
            SpotlightMetadata.sourceKeyName: "CFString",
            SpotlightMetadata.lastSourceKeyName: "CFString",
            SpotlightMetadata.schemaKeyName: "CFNumber",
            SpotlightMetadata.enabledKeyName: "CFBoolean",
        ]
        for (key, expectedType) in expectedTypes {
            XCTAssertEqual(declaredNames[key], expectedType, "\(key) type mismatch")
        }
    }

    // MARK: - Info.plist

    func testInfoPlistClaimsOnlyMarkdownUTI() throws {
        let plistURL = importerDir.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try XCTUnwrap(plist as? [String: Any])

        let docTypes = try XCTUnwrap(dict["CFBundleDocumentTypes"] as? [[String: Any]])
        XCTAssertEqual(docTypes.count, 1)
        let utis = try XCTUnwrap(docTypes[0]["LSItemContentTypes"] as? [String])
        XCTAssertEqual(utis, ["net.daringfireball.markdown"])
    }

    func testInfoPlistFactoryUUIDWired() throws {
        let plistURL = importerDir.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try XCTUnwrap(plist as? [String: Any])

        let factories = try XCTUnwrap(dict["CFPlugInFactories"] as? [String: String])
        XCTAssertEqual(factories.count, 1)
        let factoryUUID = try XCTUnwrap(factories.keys.first)
        XCTAssertEqual(factories[factoryUUID], "MetadataImporterPluginFactory")

        let types = try XCTUnwrap(dict["CFPlugInTypes"] as? [String: [String]])
        let mdImporterTypeUUID = "8B08C4BF-415B-11D8-B3F9-0003936726FC"
        let registeredFactories = try XCTUnwrap(types[mdImporterTypeUUID])
        XCTAssertEqual(registeredFactories, [factoryUUID])
    }

    func testInfoPlistPackageTypeIsBNDL() throws {
        let plistURL = importerDir.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(dict["CFBundlePackageType"] as? String, "BNDL")
    }

    func testInfoPlistDynamicRegistrationDisabled() throws {
        let plistURL = importerDir.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(dict["CFPlugInDynamicRegistration"] as? String, "NO")
    }
}
