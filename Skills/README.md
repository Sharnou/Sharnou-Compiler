# Compiler Engineering Skills

Five enforceable gates are implemented under this directory. Run them with PowerShell 7:

    pwsh -NoProfile -File .\Tools\Invoke-CompilerSkills.ps1

The harness is wired into Test.ps1 and both Windows Server 2022 workflows. It writes Build/CompilerSkills/compiler-skills-evidence.json and fails closed. A skill PASS is evidence, not milestone acceptance.
