"""Guard the production and staging Windows identities."""
from pathlib import Path
import unittest


WINDOWS = Path(__file__).resolve().parents[2] / "skilldeck-app/windows"


class WindowsStagingInputsTests(unittest.TestCase):
    def test_runner_uses_distinct_version_resources(self):
        resource = (WINDOWS / "runner/Runner.rc").read_text()
        staging, production = resource.split("#ifdef SKILLDECK_STAGING", 1)[1].split("#else", 1)
        production = production.split("#endif", 1)[0]
        for field in ("FileDescription", "ProductName"):
            self.assertIn(f'VALUE "{field}", "SkillDeck"', production)
            self.assertIn(f'VALUE "{field}", "SkillDeck Staging"', staging)
        self.assertIn('VALUE "OriginalFilename", "SkillDeck.exe"', production)
        self.assertIn('VALUE "OriginalFilename", "SkillDeckStaging.exe"', staging)
        self.assertIn('VALUE "CompanyName", "Feiyu Liu"', resource)

    def test_staging_build_uses_separate_executable_and_window(self):
        config = (WINDOWS / "CMakeLists.txt").read_text()
        runner = (WINDOWS / "runner/CMakeLists.txt").read_text()
        entry = (WINDOWS / "runner/main.cpp").read_text()
        script = (WINDOWS / "scripts/build_staging.ps1").read_text()
        self.assertIn('set(BINARY_NAME "SkillDeck")', config)
        self.assertIn('skilldeck_detect_staging(SKILLDECK_STAGING)', config)
        self.assertIn('U0tJTExERUNLX0VOVj1zdGFnaW5n', config)
        self.assertIn('if(SKILLDECK_STAGING)', runner)
        self.assertIn('OUTPUT_NAME_RELEASE "SkillDeckStaging"', runner)
        self.assertIn('RUNTIME_OUTPUT_DIRECTORY_RELEASE', runner)
        self.assertNotIn('OUTPUT_NAME "SkillDeckStaging"', runner)
        self.assertIn('flutter build windows --release --dart-define=SKILLDECK_ENV=staging', script)
        self.assertIn('runner/staging/Release/SkillDeckStaging.exe', script)
        staging, production = entry.split("#ifdef SKILLDECK_STAGING", 1)[1].split("#else", 1)
        production = production.split("#endif", 1)[0]
        self.assertIn('kWindowTitle[] = L"SkillDeck"', production)
        self.assertIn('kWindowTitle[] = L"SkillDeck Staging"', staging)
        self.assertIn(r'L"Local\\SkillDeck.SingleInstance"', production)
        self.assertIn(r'L"Local\\SkillDeck.Staging.SingleInstance"', staging)
        self.assertIn('::FindWindow(kWindowClassName, kWindowTitle)', entry)

    def test_staging_installer_uses_its_own_identity_without_registry_entries(self):
        installer = (WINDOWS / "packaging/inno/skilldeck.iss").read_text()
        self.assertIn('AppId={{4B88C1CF-8933-4C84-BDCE-1980AA1C73A4}', installer)
        self.assertIn('AppId={{96878DDB-3D74-4BBD-83E2-F80EDF4B4025}', installer)
        self.assertIn(r'DefaultDirName={localappdata}\Programs\SkillDeck' + '\n', installer)
        self.assertIn(r'DefaultDirName={localappdata}\Programs\SkillDeck Staging' + '\n', installer)
        self.assertIn('#define AppExeName "SkillDeck.exe"', installer)
        self.assertIn('#define AppExeName "SkillDeckStaging.exe"', installer)
        before, production = installer.split('#ifndef STAGING\n#define StoreScheme "skilldeck"\n')
        registry, code = production.split('[Code]')
        self.assertNotIn('#endif', registry)
        self.assertNotIn('#else', registry)
        self.assertNotIn('[Registry]', before + code)
        self.assertNotIn('URL Protocol', before + code)
        self.assertIn('[Registry]', registry)
        entries = [line for line in registry.splitlines() if line.startswith('Root:')]
        self.assertEqual(len(entries), 4)
        for entry in entries:
            self.assertTrue(entry.startswith(r'Root: HKCU; Subkey: "Software\Classes\{#StoreScheme}'))
        self.assertIn('ValueData: "URL:SkillDeck"; Flags: uninsdeletekey', entries[0])
        self.assertIn('ValueName: "URL Protocol"; ValueData: ""', entries[1])
        self.assertIn(r'\DefaultIcon"', entries[2])
        self.assertIn(r'\shell\open\command"', entries[3])
        self.assertIn(r'ValueData: """{app}\{#AppExeName}"" ""%1"""', entries[3])
        self.assertNotIn('RegWrite', before)
        self.assertIn('RegWriteExpandStringValue', code)
        self.assertIn('RegDeleteValue', code)
        self.assertTrue(code.rstrip().endswith('#endif'))
        self.assertNotIn('Associations', installer)


if __name__ == "__main__":
    unittest.main()
