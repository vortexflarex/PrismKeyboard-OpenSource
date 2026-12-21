#!/usr/bin/env python3
"""Rebuild the checked-in Xcode project without third-party project tools."""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[1]
objects = {}

def uid(label):
    return hashlib.sha256(label.encode()).hexdigest()[:24].upper()

def obj(label, **fields):
    identity = uid(label)
    objects[identity] = fields
    return identity

def serialize(value, indent=0):
    if isinstance(value, dict):
        return "{\n" + "".join("\t" * (indent + 1) + serialize(str(k)) + " = " + serialize(v, indent + 1) + ";\n" for k, v in value.items()) + "\t" * indent + "}"
    if isinstance(value, list):
        return "(\n" + "".join("\t" * (indent + 1) + serialize(v, indent + 1) + ",\n" for v in value) + "\t" * indent + ")"
    if isinstance(value, int):
        return str(value)
    return json.dumps(value, ensure_ascii=False)

project_id = uid("project")
app_id, keyboard_id, tests_id = uid("target-app"), uid("target-keyboard"), uid("target-ui-tests")
refs = {}
for directory in ["App", "Keyboard", "Shared", "UITests"]:
    for path in sorted((ROOT / directory).glob("*.swift")):
        relative = path.relative_to(ROOT).as_posix()
        refs[relative] = obj("file-" + relative, isa="PBXFileReference", lastKnownFileType="sourcecode.swift", path=relative, sourceTree="<group>")
for relative, file_type in [
    ("Resources/Assets.xcassets", "folder.assetcatalog"),
    ("Resources/PoweredByGIPHY.png", "image.png"),
    ("Configuration/PrivacyInfo.xcprivacy", "text.xml"),
    ("Configuration/App-Info.plist", "text.plist.xml"),
    ("Configuration/Keyboard-Info.plist", "text.plist.xml"),
    ("Configuration/App.entitlements", "text.plist.entitlements"),
    ("Configuration/Keyboard.entitlements", "text.plist.entitlements"),
]:
    if (ROOT / relative).exists():
        refs[relative] = obj("file-" + relative, isa="PBXFileReference", lastKnownFileType=file_type, path=relative, sourceTree="<group>")

app_product = obj("product-app", isa="PBXFileReference", explicitFileType="wrapper.application", includeInIndex=0, path="Prism.app", sourceTree="BUILT_PRODUCTS_DIR")
keyboard_product = obj("product-keyboard", isa="PBXFileReference", explicitFileType="wrapper.app-extension", includeInIndex=0, path="PrismKeyboard.appex", sourceTree="BUILT_PRODUCTS_DIR")
tests_product = obj("product-ui-tests", isa="PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex=0, path="PrismUITests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
products_group = obj("products-group", isa="PBXGroup", children=[app_product, keyboard_product, tests_product], name="Products", sourceTree="<group>")
root_group = obj("root-group", isa="PBXGroup", children=list(refs.values()) + [products_group], sourceTree="<group>")

def phase(label, kind, files):
    return obj(label, isa=kind, buildActionMask=2147483647, files=files, runOnlyForDeploymentPostprocessing=0)

def build_refs(label, paths):
    return [obj(label + path, isa="PBXBuildFile", fileRef=refs[path]) for path in paths if path in refs]

shared = [p for p in refs if p.startswith("Shared/") and p.endswith(".swift")]
app_sources = build_refs("app-source-", shared + [p for p in refs if p.startswith("App/") and p.endswith(".swift")])
keyboard_sources = build_refs("keyboard-source-", shared + [p for p in refs if p.startswith("Keyboard/") and p.endswith(".swift")])
tests_sources = build_refs("ui-test-source-", [p for p in refs if p.startswith("UITests/") and p.endswith(".swift")])
app_resources = build_refs("app-resource-", ["Resources/Assets.xcassets", "Configuration/PrivacyInfo.xcprivacy"])
keyboard_resources = build_refs("keyboard-resource-", ["Resources/PoweredByGIPHY.png", "Configuration/PrivacyInfo.xcprivacy"])

proxy = obj("keyboard-proxy", isa="PBXContainerItemProxy", containerPortal=project_id, proxyType=1, remoteGlobalIDString=keyboard_id, remoteInfo="PrismKeyboard")
dependency = obj("keyboard-dependency", isa="PBXTargetDependency", target=keyboard_id, targetProxy=proxy)
embed_file = obj("embed-keyboard-file", isa="PBXBuildFile", fileRef=keyboard_product, settings={"ATTRIBUTES": ["CodeSignOnCopy", "RemoveHeadersOnCopy"]})
embed_phase = obj("embed-keyboard-phase", isa="PBXCopyFilesBuildPhase", buildActionMask=2147483647, dstPath="", dstSubfolderSpec=13, files=[embed_file], name="Embed App Extensions", runOnlyForDeploymentPostprocessing=0)

common = {
    "SWIFT_VERSION": "5.0", "IPHONEOS_DEPLOYMENT_TARGET": "16.0", "SDKROOT": "iphoneos",
    "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17", "SWIFT_EMIT_LOC_STRINGS": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "PRISM_BUNDLE_ID": "org.prismkeyboard.personal", "PRISM_APP_GROUP": "group.$(PRISM_BUNDLE_ID)",
}
def config_list(label, build_settings):
    configs = []
    for name in ["Debug", "Release"]:
        settings = dict(build_settings)
        settings["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone" if name == "Debug" else "-O"
        settings["DEBUG_INFORMATION_FORMAT"] = "dwarf" if name == "Debug" else "dwarf-with-dsym"
        if name == "Debug":
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG $(inherited)"
            settings["ENABLE_TESTABILITY"] = "YES"
        configs.append(obj(label + "-" + name, isa="XCBuildConfiguration", buildSettings=settings, name=name))
    return obj(label + "-list", isa="XCConfigurationList", buildConfigurations=configs, defaultConfigurationIsVisible=0, defaultConfigurationName="Release")

project_configs = config_list("project-config", common)
base_target = {
    "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": "", "GENERATE_INFOPLIST_FILE": "NO",
    "TARGETED_DEVICE_FAMILY": "1,2", "MARKETING_VERSION": "1.0.10", "CURRENT_PROJECT_VERSION": "11",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
}
app_settings = dict(base_target, PRODUCT_NAME="Prism", PRODUCT_MODULE_NAME="Prism", PRODUCT_BUNDLE_IDENTIFIER="$(PRISM_BUNDLE_ID)", INFOPLIST_FILE="Configuration/App-Info.plist", CODE_SIGN_ENTITLEMENTS="Configuration/App.entitlements", ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon")
keyboard_settings = dict(base_target, PRODUCT_NAME="PrismKeyboard", PRODUCT_MODULE_NAME="PrismKeyboard", PRODUCT_BUNDLE_IDENTIFIER="$(PRISM_BUNDLE_ID).Keyboard", INFOPLIST_FILE="Configuration/Keyboard-Info.plist", CODE_SIGN_ENTITLEMENTS="Configuration/Keyboard.entitlements", APPLICATION_EXTENSION_API_ONLY="YES", SKIP_INSTALL="YES")
keyboard_settings["LD_RUNPATH_SEARCH_PATHS"] = ["$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"]

obj("target-app", isa="PBXNativeTarget", buildConfigurationList=config_list("app-config", app_settings), buildPhases=[phase("app-sources", "PBXSourcesBuildPhase", app_sources), phase("app-frameworks", "PBXFrameworksBuildPhase", []), phase("app-resources", "PBXResourcesBuildPhase", app_resources), embed_phase], buildRules=[], dependencies=[dependency], name="Prism", productName="Prism", productReference=app_product, productType="com.apple.product-type.application")
obj("target-keyboard", isa="PBXNativeTarget", buildConfigurationList=config_list("keyboard-config", keyboard_settings), buildPhases=[phase("keyboard-sources", "PBXSourcesBuildPhase", keyboard_sources), phase("keyboard-frameworks", "PBXFrameworksBuildPhase", []), phase("keyboard-resources", "PBXResourcesBuildPhase", keyboard_resources)], buildRules=[], dependencies=[], name="PrismKeyboard", productName="PrismKeyboard", productReference=keyboard_product, productType="com.apple.product-type.app-extension")
test_proxy = obj("ui-test-app-proxy", isa="PBXContainerItemProxy", containerPortal=project_id, proxyType=1, remoteGlobalIDString=app_id, remoteInfo="Prism")
test_dependency = obj("ui-test-app-dependency", isa="PBXTargetDependency", target=app_id, targetProxy=test_proxy)
tests_settings = dict(base_target, PRODUCT_NAME="PrismUITests", PRODUCT_BUNDLE_IDENTIFIER="$(PRISM_BUNDLE_ID).UITests", GENERATE_INFOPLIST_FILE="YES", TEST_TARGET_NAME="Prism", CODE_SIGNING_ALLOWED="NO")
obj("target-ui-tests", isa="PBXNativeTarget", buildConfigurationList=config_list("ui-tests-config", tests_settings), buildPhases=[phase("ui-test-sources", "PBXSourcesBuildPhase", tests_sources), phase("ui-test-frameworks", "PBXFrameworksBuildPhase", [])], buildRules=[], dependencies=[test_dependency], name="PrismUITests", productName="PrismUITests", productReference=tests_product, productType="com.apple.product-type.bundle.ui-testing")
obj("project", isa="PBXProject", attributes={"LastSwiftUpdateCheck": "1600", "LastUpgradeCheck": "1600", "BuildIndependentTargetsInParallel": "YES", "TargetAttributes": {app_id: {"CreatedOnToolsVersion": "16.0", "SystemCapabilities": {"com.apple.ApplicationGroups.iOS": {"enabled": 1}}}, keyboard_id: {"CreatedOnToolsVersion": "16.0", "SystemCapabilities": {"com.apple.ApplicationGroups.iOS": {"enabled": 1}}}, tests_id: {"CreatedOnToolsVersion": "16.0", "TestTargetID": app_id}}}, buildConfigurationList=project_configs, compatibilityVersion="Xcode 14.0", developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "Base"], mainGroup=root_group, productRefGroup=products_group, projectDirPath="", projectRoot="", targets=[app_id, keyboard_id, tests_id])
document = {"archiveVersion": 1, "classes": {}, "objectVersion": 56, "objects": objects, "rootObject": project_id}
project_dir = ROOT / "PrismKeyboard.xcodeproj"
project_dir.mkdir(exist_ok=True)
(project_dir / "project.pbxproj").write_text("// !$*UTF8*$!\n" + serialize(document) + "\n")
schemes = project_dir / "xcshareddata/xcschemes"
schemes.mkdir(parents=True, exist_ok=True)
buildable = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_id}" BuildableName="Prism.app" BlueprintName="Prism" ReferencedContainer="container:PrismKeyboard.xcodeproj"/>'
(schemes / "Prism.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildable}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tests_id}" BuildableName="PrismUITests.xctest" BlueprintName="PrismUITests" ReferencedContainer="container:PrismKeyboard.xcodeproj"/></TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print("Created PrismKeyboard.xcodeproj with app + keyboard extension.")
