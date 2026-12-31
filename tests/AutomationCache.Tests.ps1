BeforeAll {
    $Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $Root 'Modules/Private/0.MainFunctions/Start-ARIProcessOrchestration.ps1')
    . (Join-Path $Root 'Modules/Private/2.ProcessingFunctions/Start-ARIAutProcessJob.ps1')
    . (Join-Path $Root 'Modules/Private/2.ProcessingFunctions/Build-ARICacheFiles.ps1')
}

Describe 'Automation processing' {
    It "has nothing left to cache after a full batch" {
        function Get-ARIUnsupportedData { }
        function Clear-ARIMemory { }
        Mock Start-ARIAutProcessJob { }
        Mock Get-Job { }
        Mock Wait-Job { }
        Mock Receive-Job { }
        $null = Start-ARIProcessOrchestration -DefaultPath $TestDrive -Automation ([switch]$true)
        Should -Invoke Receive-Job -Times 0 -Exactly
    }

    It 'caches the jobs in the final partial batch' {
        function Get-ARIUnsupportedData { }
        function Clear-ARIMemory { }
        Mock Start-ARIAutProcessJob {
            Start-ThreadJob -Name 'ResourceJob_PartialTest' -ScriptBlock {
                @{ TestModule = @([PSCustomObject]@{ ID = 'cached-resource' }) }
            } | Out-Null
        }

        $Cache = (New-Item -ItemType Directory (Join-Path $TestDrive 'ReportCache')).FullName
        $null = Start-ARIProcessOrchestration -DefaultPath $TestDrive -Automation ([switch]$true)
        $File = Join-Path $Cache 'PartialTest.json'
        $File | Should -Exist
        Should -Invoke Start-ARIAutProcessJob -Exactly -Times 1 -ParameterFilter { $DefaultPath -eq $TestDrive }
        (Get-Content -LiteralPath $File -Raw | ConvertFrom-Json).TestModule.ID | Should -Be 'cached-resource'
    }
}
