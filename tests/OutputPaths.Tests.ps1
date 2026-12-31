BeforeAll {
    . "$PSScriptRoot/../Modules/Private/0.MainFunctions/Get-ARIOutputPaths.ps1"
}

Describe 'Report and diagram paths' {
    BeforeEach {
        Mock Get-Date { '2000-01-01_00_00' } -ParameterFilter { $Format -eq 'yyyy-MM-dd_HH_mm' }
    }

    It 'keeps the original filenames for the first run' {
        $Paths = Get-ARIOutputPaths $TestDrive 'ARI'
        $Paths.Report | Should -Be (Join-Path $TestDrive 'ARI_Report_2000-01-01_00_00.xlsx')
        $Paths.Diagram | Should -Be (Join-Path $TestDrive 'ARI_Diagram_2000-01-01_00_00.xml')
    }

    It 'skips existing workbooks and diagrams with a shared suffix' {
        $Prior = Join-Path $TestDrive 'ARI_Report_2000-01-01_00_00.xlsx'
        Set-Content -LiteralPath $Prior -Value 'previous run'
        (Get-ARIOutputPaths $TestDrive 'ARI').Report | Should -Be (Join-Path $TestDrive 'ARI_Report_2000-01-01_00_00_2.xlsx')
        Set-Content -LiteralPath (Join-Path $TestDrive 'ARI_Diagram_2000-01-01_00_00_2.xml') -Value 'diagram'
        $Paths = Get-ARIOutputPaths $TestDrive 'ARI'
        $Paths.Report | Should -Be (Join-Path $TestDrive 'ARI_Report_2000-01-01_00_00_3.xlsx')
        $Paths.Diagram | Should -Be (Join-Path $TestDrive 'ARI_Diagram_2000-01-01_00_00_3.xml')
        Get-Content -LiteralPath $Prior | Should -Be 'previous run'
        Should -Invoke Get-Date -Times 2 -Exactly -ParameterFilter { $Format -eq 'yyyy-MM-dd_HH_mm' }
    }
}
