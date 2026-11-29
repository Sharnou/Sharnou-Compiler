Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-H4M1M6ReplaySuiteContract {
    return @(
        [pscustomobject]@{
            Id='stage2'; Name='M1-M6 Stage 2'; Runner='Tests\Test-Stage2.ps1'
            OriginalRunner='Tests\Test-Stage2.ps1'; ExpectedCases=25
            SummaryPattern='(?im)^Stage 2 tests:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) total\.'
            SuccessMarker='Stage 2 test result: PASS'
        },
        [pscustomobject]@{
            Id='stage4'; Name='M1-M6 Stage 4'; Runner='Tests\Test-Stage4.ps1'
            OriginalRunner='Tests\Test-Stage4.ps1'; ExpectedCases=20
            SummaryPattern='(?im)^Stage 4 tests:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) total\.'
            SuccessMarker='Stage 4 test result: PASS'
        },
        [pscustomobject]@{
            Id='pe-verifier'; Name='M1-M6 PE verifier'; Runner='Tests\Test-PEVerifier.ps1'
            OriginalRunner='Tests\Test-PEVerifier.ps1'; ExpectedCases=4
            SummaryPattern='(?im)^PE verifier tests:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) total\.'
            SuccessMarker='PE verifier test result: PASS'
        },
        [pscustomobject]@{
            Id='stage5'; Name='M1-M6 Stage 5'; Runner='Tests\Test-Stage5.ps1'
            OriginalRunner='Tests\Test-Stage5.ps1'; ExpectedCases=25
            SummaryPattern='(?im)^Stage 5 tests:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) total\.'
            SuccessMarker='Stage 5 test result: PASS'
        },
        [pscustomobject]@{
            Id='stage6'; Name='M1-M6 Stage 6'; Runner='Tests\Test-Stage6.ps1'
            OriginalRunner='Tests\Test-Stage6.ps1'; ExpectedCases=9
            SummaryPattern='(?im)^Stage 6 tests:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) total\.'
            SuccessMarker='Stage 6 test result: PASS'
        }
    )
}

Export-ModuleMember -Function Get-H4M1M6ReplaySuiteContract
