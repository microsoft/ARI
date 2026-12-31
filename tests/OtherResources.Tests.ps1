<#
Tests for the 'Other Resources' worksheet. All data is made up and nothing connects to Azure.
The end-to-end tests run the real Invoke-ARI, with its real jobs and Excel output, on replaced Az cmdlets.
Needs Pester 5 and ImportExcel. The end-to-end tests also need the modules in the ARI manifest,
because ARI's own jobs load the manifest.

Invoke-Pester -Path ./tests
#>

BeforeDiscovery {
    $Manifest = Import-PowerShellDataFile (Join-Path (Split-Path $PSScriptRoot -Parent) 'AzureResourceInventory.psd1')
    $MissingModules = @($Manifest.RequiredModules | Where-Object { !(Get-Module -ListAvailable -Name $_) })
    $ModuleFiles = @(Get-ChildItem (Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Public/InventoryModules/*/*.ps1') |
        ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } })
}

BeforeAll {
    Import-Module ImportExcel
    $Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $Root 'Modules/Private/3.ReportingFunctions/Get-ARIUnlistedResources.ps1')
    . (Join-Path $Root 'Modules/Private/3.ReportingFunctions/Build-ARIOtherResourcesReport.ps1')
    . (Join-Path $Root 'Modules/Private/3.ReportingFunctions/Start-ARIExcelJob.ps1')
    . (Join-Path $Root 'Modules/Private/1.ExtractionFunctions/Invoke-ARIInventoryLoop.ps1')

    # Text, so the end-to-end runspace can use it too
    $FakeResource = @'
    function global:New-FakeResource {
        Param($Type, $Name, $Kind = '', $Properties = @{}, $Tags)
        $Resource = [PSCustomObject]@{
            id = "/subscriptions/sub-id-a/resourceGroups/rg-test/providers/$Type/$Name"; name = $Name; type = $Type; tenantId = 'tenant'; kind = $Kind
            location = 'testregion'; resourceGroup = 'rg-test'; subscriptionId = 'sub-id-a'; managedBy = ''; sku = [PSCustomObject]@{ name = 'Standard' }
            plan = $null; properties = [PSCustomObject]$Properties; identity = $null; zones = $null; extendedLocation = $null
        }
        if ($Tags) { $Resource | Add-Member tags ([PSCustomObject]$Tags) }
        $Resource
    }
'@
    . ([scriptblock]::Create($FakeResource))

    function Read-Report {
        Param($File)
        $Excel = Open-ExcelPackage -Path $File
        $Overview = @{}
        $Sheet = $Excel.Workbook.Worksheets['Overview']
        if ($Sheet)
            {
                foreach ($Row in 7..$Sheet.Dimension.End.Row) { if ($Sheet.Cells[$Row, 1].Value) { $Overview[[string]$Sheet.Cells[$Row, 1].Value] = $Sheet.Cells[$Row, 2].Value } }
                $Total = ($Sheet.Drawings | Where-Object Name -eq 'RGs').RichText.Text -join ''
                $PivotSources = @($Sheet.PivotTables | ForEach-Object { $_.CacheDefinition.SourceRange.Worksheet.Name })
            }
        $Report = [PSCustomObject]@{ Worksheets = @($Excel.Workbook.Worksheets.Name); Overview = $Overview; Total = $Total; PivotSources = $PivotSources; Other = @() }
        Close-ExcelPackage $Excel -NoSave
        if ('Other Resources' -in $Report.Worksheets) { $Report.Other = @(Import-Excel -Path $File -WorksheetName 'Other Resources') }
        $Report
    }
}

AfterAll { Remove-Item Function:\New-FakeResource -ErrorAction SilentlyContinue }

Describe 'Inventory modules' {
    # Without the resource ID in its rows, everything the module lists would also be in Other Resources
    It "<Name> writes the resource ID in the 'ID' field" -TestCases $ModuleFiles {
        Get-Content $Path -Raw | Should -Match "'ID'\s*=\s*\`$1\.id"
    }
}

Describe 'Get-ARIUnlistedResources' {
    BeforeEach {
        $Folder = Join-Path $TestDrive ([guid]::NewGuid())
        $Cache = (New-Item -ItemType Directory (Join-Path $Folder 'ReportCache')).FullName
    }

    It 'lists only resources without a row, whatever the case of the ID' {
        $Listed = New-FakeResource 'microsoft.cognitiveservices/accounts' 'speech' 'SpeechServices'
        @{ SpeechService = @(@{ ID = $Listed.id.ToUpper() }); Empty = $null } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'AI.json')
        $Rows = @(Get-ARIUnlistedResources @($Listed, (New-FakeResource 'microsoft.cognitiveservices/accounts' 'gpt' 'OpenAI'), (New-FakeResource 'microsoft.brandnew/things' 'new1')) $Cache)
        $Rows.Name | Should -Be 'gpt', 'new1'
        $Rows[0].Kind | Should -Be 'OpenAI'
    }

    It 'lists a resource once when the extraction returned it twice' {
        $Resource = New-FakeResource 'microsoft.cdn/profiles' 'cdn1'
        @(Get-ARIUnlistedResources @($Resource, $Resource) $Cache).Count | Should -Be 1
    }

    It 'lists a type that a module only reads for the row of another resource' {
        @(Get-ARIUnlistedResources @(New-FakeResource 'microsoft.network/firewallpolicies' 'unattached') $Cache).Count | Should -Be 1
    }

    It 'skips records without an ID and operational records' {
        $Resources = @('ARI/VM/SKU', 'ARI/VM/Quotas', 'ARI/STORAGE/CAPACITY', 'Microsoft.Advisor/advisorScore', 'microsoft.support/supporttickets',
            'Microsoft.ResourceHealth/events', 'Microsoft.Consumption/reservationRecommendations' | ForEach-Object { New-FakeResource $_ 'x' })
        $Resources += [PSCustomObject]@{ type = 'microsoft.cdn/profiles'; name = 'no-id' }
        Get-ARIUnlistedResources $Resources $Cache | Should -BeNullOrEmpty
    }
}

Describe 'Start-ARIExcelJob' {
    BeforeEach {
        function Clear-ARIMemory { }
        $Cache = (New-Item -ItemType Directory (Join-Path $TestDrive ([guid]::NewGuid()))).FullName
        $File = Join-Path $Cache 'report.xlsx'
        $FailedModules = [System.Collections.Generic.List[string]]::new()
    }

    It 'reports only the module whose worksheet was not saved, in any position' -TestCases @(
        @{ Sheet = 'Load Balancers'; Failed = 'Network_1/LoadBalancer'; Id = 'lb' }
        @{ Sheet = 'Route Tables'; Failed = 'Network_1/RouteTables'; Id = 'rt' }
        @{ Sheet = 'Virtual WAN'; Failed = 'Network_2/VirtualWAN'; Id = 'wan' }
    ) {
        @{ LoadBalancer = @(@{ ID = 'lb'; 'Resource U' = 1 }); RouteTables = @(@{ ID = 'rt'; 'Resource U' = 1 }) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_1.json')
        @{ VirtualWAN = @(@{ ID = 'wan'; 'Resource U' = 1 }) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_2.json')
        Mock Export-Excel { } -ParameterFilter { $WorksheetName -eq $Sheet }

        $null = Start-ARIExcelJob -ReportCache $Cache -File $File -TableStyle Light19 -FailedModules $FailedModules 3>$null
        $FailedModules | Should -Be $Failed
        $Resources = 'lb', 'rt', 'wan' | ForEach-Object { [PSCustomObject]@{ id = $_; type = 'test/type' } }
        (Get-ARIUnlistedResources $Resources $Cache $FailedModules).id | Should -Be $Id
    }

    It 'skips empty caches, protects a same-name sheet, and still exports other modules to a relative path' {
        [PSCustomObject]@{ Marker = 'untouched' } | Export-Excel -Path $File -WorksheetName 'route tables'
        @{ LoadBalancer = @(@{ ID = 'lb'; 'Resource U' = 1 }); RouteTables = @(@{ ID = 'rt'; 'Resource U' = 1 }); PublicDNS = @() } |
            ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_1.json')

        Push-Location $Cache
        try {
            $Warnings = @(Start-ARIExcelJob -ReportCache $Cache -File './report.xlsx' -TableStyle Light19 -FailedModules $FailedModules 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        }
        finally { Pop-Location }

        $FailedModules | Should -Be 'Network_1/RouteTables'
        ($Warnings.Message -join "`n") | Should -Match "Module 'RouteTables'.*already exists"
        ($Warnings.Message -join "`n") | Should -Not -Match "Module 'PublicDNS'"
        (Import-Excel -Path $File -WorksheetName 'route tables').Marker | Should -Be 'untouched'
        @(Import-Excel -Path $File -WorksheetName 'Load Balancers').Count | Should -Be 1
    }

    It 'does not mistake an unrelated worksheet for the module output' {
        @{ RouteTables = @(@{ ID = 'rt'; 'Resource U' = 1 }) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_1.json')
        Mock Export-Excel {
            [PSCustomObject]@{ Marker = 'other' } | ImportExcel\Export-Excel -Path $Path -WorksheetName 'Different Sheet'
        } -ParameterFilter { $WorksheetName -eq 'Route Tables' }

        $null = Start-ARIExcelJob -ReportCache $Cache -File $File -TableStyle Light19 -FailedModules $FailedModules 3>$null
        $FailedModules | Should -Be 'Network_1/RouteTables'
        (Import-Excel -Path $File -WorksheetName 'Different Sheet').Marker | Should -Be 'other'
    }

    It 'falls back after a terminating module error without omitting resources listed by another module' {
        $ErrorActionPreference = 'Continue'
        @{ LoadBalancer = @(@{ ID = 'shared'; 'Resource U' = 1 }); RouteTables = @(@{ ID = 'rt'; 'Resource U' = 1 }, @{ ID = 'shared'; 'Resource U' = 1 }) } |
            ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_1.json')
        Mock Export-Excel { throw 'Simulated terminating export error' } -ParameterFilter { $WorksheetName -eq 'Route Tables' }
        $Warnings = @(Start-ARIExcelJob -ReportCache $Cache -File $File -TableStyle Light19 -FailedModules $FailedModules 3>&1 |
            Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        ($Warnings.Message -join "`n") | Should -Match 'Simulated terminating export error'
        $FailedModules | Should -Be 'Network_1/RouteTables'
        $Resources = 'rt', 'shared' | ForEach-Object { [PSCustomObject]@{ id = $_; type = 'test/type' } }
        (Get-ARIUnlistedResources $Resources $Cache $FailedModules).id | Should -Be 'rt'
    }

    It 'stops explicitly rather than classifying modules if the workbook becomes unreadable' {
        @{ RouteTables = @(@{ ID = 'rt'; 'Resource U' = 1 }) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $Cache 'Network_1.json')
        Mock Export-Excel { [System.IO.File]::WriteAllText($Path, 'not an xlsx') } -ParameterFilter { $WorksheetName -eq 'Route Tables' }

        { Start-ARIExcelJob -ReportCache $Cache -File $File -TableStyle Light19 -FailedModules $FailedModules } |
            Should -Throw '*Cannot verify worksheets in report*'
        $FailedModules | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-ARIInventoryLoop pagination' {
    It 'keeps collected pages after a non-terminating retry failure (<Count> subscriptions)' -TestCases @(
        @{ Count = 1 }
        @{ Count = 201 }
    ) {
        function Search-AzGraph { [CmdletBinding()] Param($Query, $First, $Subscription, $SkipToken) }
        Mock Search-AzGraph {
            if ($SkipToken) {
                if ($First -eq 1000) { throw 'Simulated 1000-row page error' }
                Write-Error 'Simulated 100-row retry error' -ErrorAction Continue
                return
            }
            $LastBatch = 'sub-201' -in $Subscription
            $Page = [System.Collections.ArrayList]@([PSCustomObject]@{ id = if ($LastBatch) { 'last-batch' } else { 'first-page' } })
            Add-Member -InputObject $Page -NotePropertyName SkipToken -NotePropertyValue $(if (!$LastBatch) { 'next' })
            Write-Output -InputObject $Page -NoEnumerate
        }
        $Subscriptions = @(1..$Count | ForEach-Object { "sub-$_" })
        $Results = @(Invoke-ARIInventoryLoop -GraphQuery 'resources' -FSubscri $Subscriptions -LoopName 'Resources' 2>&1)
        $Errors = @($Results | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $Rows = @($Results | Where-Object id | Select-Object -ExpandProperty id)
        $Errors.Exception.Message | Should -Be 'Simulated 100-row retry error'
        $Rows[0] | Should -Be 'first-page'
        if ($Count -gt 200) { $Rows[1] | Should -Be 'last-batch' }
        Should -Invoke Search-AzGraph -Times 1 -Exactly -ParameterFilter { $SkipToken -eq 'next' -and $First -eq 100 }
    }
}

Describe 'Build-ARIOtherResourcesReport' {
    It 'writes no worksheet when there is nothing to list' {
        $File = Join-Path $TestDrive 'none.xlsx'
        Build-ARIOtherResourcesReport -ReportCache $TestDrive -File $File -TableStyle 'Light19' -InTag $false
        $File | Should -Not -Exist
    }

    It 'preserves literal tag values and counts resources once across worksheets' {
        $Cache = (New-Item -ItemType Directory (Join-Path $TestDrive 'literal-cache')).FullName
        $File = Join-Path $TestDrive 'literal.xlsx'
        $Resources = @(
            New-FakeResource 'microsoft.cdn/profiles' '001' -Tags ([ordered]@{ expression = '=1+1'; code = '00007'; time = '2026-01-01T11:11:11Z' })
            New-FakeResource 'microsoft.cdn/profiles' 'untagged'
            New-FakeResource 'microsoft.cdn/profiles' 'dictionary'
        )
        $Resources[2] | Add-Member tags ([ordered]@{ 'URL' = 'https://example.com'; 'Empty' = '' })
        Build-ARIOtherResourcesReport -ReportCache $Cache -File $File -TableStyle Light19 -InTag $true -Resources $Resources -MaxRows 5
        $Excel = Open-ExcelPackage -Path $File
        try {
            $Main = $Excel.Workbook.Worksheets['Other Resources']
            $Next = $Excel.Workbook.Worksheets['Other Resources 2']
            $Main.Dimension.End.Row | Should -Be 5
            $Main.Cells['C2'].Value | Should -BeExactly '001'
            $Main.Cells['C2'].Value | Should -BeOfType ([string])
            $Main.Cells['G2'].Value | Should -BeExactly $Resources[0].id
            $Main.Cells['I2'].Value | Should -BeExactly '=1+1'
            $Main.Cells['I2'].Formula | Should -BeNullOrEmpty
            $Main.Cells['I3'].Value | Should -BeExactly '00007'
            $Main.Cells['I4'].Value | Should -BeExactly '2026-01-01T11:11:11Z'
            $Main.Cells['J2:J5'].Value | ForEach-Object { $_ } | Should -Be 1, 0, 0, 1
            $Next.Cells['I2'].Value | Should -BeExactly 'https://example.com'
            $Next.Cells['I2'].Hyperlink | Should -BeNullOrEmpty
            $Next.Cells['H3'].Value | Should -BeExactly 'Empty'
            $Next.Cells['J3'].Value | Should -Be 0
            $Main.Tables.Name | Should -Be 'OtherResTable_2_1'
            $Next.Tables.Name | Should -Be 'OtherResTable_1_2'
        }
        finally { Close-ExcelPackage $Excel -NoSave }
    }

    It 'writes and reopens all 50,000 resources across multiple bulk-write boundaries' {
        $Cache = (New-Item -ItemType Directory (Join-Path $TestDrive 'bulk-cache')).FullName
        $File = Join-Path $TestDrive 'bulk.xlsx'
        $Resources = @(1..50000 | ForEach-Object { New-FakeResource 'microsoft.cdn/profiles' "resource-$_" })
        Build-ARIOtherResourcesReport -ReportCache $Cache -File $File -TableStyle Light19 -Resources $Resources
        $Excel = Open-ExcelPackage -Path $File
        try {
            $Sheet = $Excel.Workbook.Worksheets['Other Resources']
            $Sheet.Dimension.End.Row | Should -Be 50001
            $Sheet.Cells['C4097'].Value | Should -Be 'resource-4096'
            $Sheet.Cells['C4098'].Value | Should -Be 'resource-4097'
            $Sheet.Cells['C50001'].Value | Should -Be 'resource-50000'
            $Sheet.Tables.Name | Should -Be 'OtherResTable_50000_1'
        }
        finally { Close-ExcelPackage $Excel -NoSave }
    }
}

Describe 'Invoke-ARI' -Skip:($MissingModules.Count -gt 0) {
    BeforeAll {
        # ARI expects that errors do not stop it. Pester runs tests inside a try block, where they would,
        # so ARI gets its own runspace, like in a normal session.
        function Invoke-SimulatedARI {
            Param($Arguments = @{}, $Scenario = '')
            $Folder = Join-Path $TestDrive ([guid]::NewGuid())
            $PowerShell = [powershell]::Create()
            $Script = {
                Param($Root, $FakeResource, $Folder, $Arguments, $Scenario)
                Import-Module ImportExcel
                . ([scriptblock]::Create($FakeResource))
                $global:Queries = [System.Collections.Generic.List[string]]::new()
                $global:RestRequests = [System.Collections.Generic.List[string]]::new()
                $global:FakeTables = @{
                    resources = @(
                        New-FakeResource 'microsoft.network/routetables' 'routes1' -Tags @{ env = 'test' } -Properties @{ routes = @([PSCustomObject]@{ name = 'r1'; properties = [PSCustomObject]@{ addressPrefix = 'test'; nextHopType = 'None' } }) }
                        New-FakeResource 'microsoft.cognitiveservices/accounts' 'speech1' 'SpeechServices' -Properties @{ dateCreated = '2026-01-01T11:11:11Z' }
                        New-FakeResource 'microsoft.cognitiveservices/accounts' 'gpt1' 'OpenAI'
                        New-FakeResource 'microsoft.cdn/profiles' 'cdn1' -Tags ([ordered]@{ env = 'test'; owner = 'me' })
                        New-FakeResource 'microsoft.web/serverfarms' 'plan1'
                        New-FakeResource 'microsoft.logic/workflows' 'flow1'
                    )
                    networkresources = @(New-FakeResource 'microsoft.network/firewallpolicies' 'fwpolicy1')
                }
                if ($Scenario -eq 'Empty') { $global:FakeTables = @{} }
                function global:Search-AzGraph {
                    [CmdletBinding()] Param([string]$Query, [int]$First, [string[]]$Subscription, [string]$SkipToken, [int]$Skip)
                    $global:Queries.Add($Query)
                    $Rows = @($global:FakeTables[($Query.Trim() -split '\s')[0]] | Where-Object { $_ })
                    if ($Query -match 'type !in \(([^)]*)\)') { $Excluded = $Matches[1] -split ',' | ForEach-Object { $_.Trim(" '") }; $Rows = @($Rows | Where-Object { $_.type -notin $Excluded }) }
                    if ($Subscription) { $Rows = @($Rows | Where-Object subscriptionId -in $Subscription) }
                    $Page = [System.Collections.ArrayList]$Rows
                    Add-Member -InputObject $Page -NotePropertyName SkipToken -NotePropertyValue $null
                    Write-Output -InputObject $Page -NoEnumerate
                }
                $global:FakeSubscriptions = [PSCustomObject]@{ id = "sub-id-a"; name = "sub-a"; State = "Enabled" }
                function global:Get-AzSubscription { [CmdletBinding()] Param($TenantId, $SubscriptionId) $global:FakeSubscriptions }
                function global:Get-AzContext { [CmdletBinding()] Param() [PSCustomObject]@{ Environment = [PSCustomObject]@{ ResourceManagerUrl = 'https://localhost/' } } }
                function global:Get-AzAccessToken { [CmdletBinding()] Param([switch]$AsSecureString) [PSCustomObject]@{ Token = (ConvertTo-SecureString 'simulated' -AsPlainText -Force) } }
                function global:Connect-AzAccount { [CmdletBinding()] Param([switch]$Identity) [PSCustomObject]@{ context = [PSCustomObject]@{ Subscription = 'sub-a' } } }
                function global:Set-AzContext { [CmdletBinding()] Param($SubscriptionName, $DefaultProfile) }
                function global:New-AzStorageContext { [CmdletBinding()] Param($StorageAccountName, [switch]$UseConnectedAccount) 'context' }
                function global:Set-AzStorageBlobContent { [CmdletBinding()] Param($File, $Container, $Context, [switch]$Force) }
                $Module = Import-Module (Join-Path $Root 'AzureResourceInventory.psm1') -Force -PassThru
                & $Module {
                    function script:Invoke-ARIRestParallel {
                        Param($Requests, $Header)
                        foreach ($Request in $Requests) { $global:RestRequests.Add($Request.Key) }
                        @{}
                    }
                    function script:Invoke-RestMethod { throw 'Simulated: no network' }
                    function script:Connect-ARILoginSession { 'tenant' }
                    function script:Build-ARIExcelComObject { }
                    function script:Get-InstalledModule { Param($Name) [PSCustomObject]@{ Version = '3.6.17' } }
                }
                if ($Scenario -eq 'ExportFailure') {
                    # Like a failed save: an error that does not stop ARI, and no worksheet
                    & $Module {
                        function script:Export-Excel {
                            if ($args -contains 'Route Tables') { Write-Error 'Simulated save failure'; return }
                            $input | ImportExcel\Export-Excel @args
                        }
                    }
                }
                $Defaults = @{ Lite = $true; SkipAPIs = $true }
                foreach ($Key in $Defaults.Keys) { if (!$Arguments.ContainsKey($Key)) { $Arguments[$Key] = $Defaults[$Key] } }
                $null = Invoke-ARI -TenantID 'tenant' -ReportDir $Folder -ReportName 'ARI' -NoAutoUpdate -SkipDiagram -SkipVMDetails @Arguments
                [PSCustomObject]@{ Queries = $global:Queries.ToArray(); RestRequests = $global:RestRequests.ToArray() }
            }
            try
                {
                    $null = $PowerShell.AddScript($Script.ToString()).AddArgument($Root).AddArgument($FakeResource).AddArgument($Folder).AddArgument($Arguments).AddArgument($Scenario)
                    $Calls = $PowerShell.Invoke()[0]
                    if ($Scenario -eq 'ExportFailure') { $PowerShell.Streams.Error | Should -BeLike '*Simulated save failure*' }
                    else { $PowerShell.Streams.Error | Should -BeNullOrEmpty }
                    $Files = @(Get-ChildItem $Folder -Filter '*.xlsx' | Sort-Object LastWriteTime)
                    $Report = Read-Report $Files[-1].FullName
                    $Report | Add-Member Queries $Calls.Queries
                    $Report | Add-Member RestRequests $Calls.RestRequests
                    $Report
                }
            finally { $PowerShell.Dispose() }
        }
    }

    It 'adds the worksheet by default, without duplicates or damage to the Overview' {
        $Report = Invoke-SimulatedARI
        $Report.Other.Name | Sort-Object | Should -Be 'cdn1', 'fwpolicy1', 'gpt1'
        $Report.Other[0].PSObject.Properties.Name | Should -Be 'Subscription', 'Resource Group', 'Name', 'Resource Type', 'Kind', 'Location', 'Resource ID', 'Resource U'
        $Report.Worksheets | Should -Contain 'Route Tables'
        $Report.Overview['Other Resources'] | Should -Be 3
        $Report.Total | Should -Match '\b6$'
        $Report.PivotSources | Should -Contain 'Subscriptions'
        $Report.PivotSources | Should -Not -Contain 'Other Resources'
        @($Report.Queries | Where-Object { $_ -match '^resources ' }).Count | Should -Be 1
        $Report.Queries.Count | Should -Be 8
        $Report.RestRequests.Count | Should -Be 0
    }

    It 'lists the resources of a worksheet that could not be saved (<Mode>)' -TestCases @(
        @{ Mode = 'Lite'; Options = @{} }
        @{ Mode = 'non-Lite with SkipPolicy'; Options = @{ Lite = $false; SkipPolicy = $true; SkipAPIs = $false } }
    ) {
        $Report = Invoke-SimulatedARI $Options 'ExportFailure'
        $Report.Worksheets | Should -Not -Contain 'Route Tables'
        $Report.Other.Name | Sort-Object | Should -Be 'cdn1', 'fwpolicy1', 'gpt1', 'routes1'
        $Report.Total | Should -Match '\b6$'
    }

    It 'adds the tag columns with -IncludeTags' {
        $Report = Invoke-SimulatedARI @{ IncludeTags = $true }
        @($Report.Other | Where-Object Name -eq 'cdn1').'Tag Name' | Should -Be 'env', 'owner'
        $Report.Overview['Other Resources'] | Should -Be 3
    }

    It 'gives the same list in Automation mode' {
        $Report = Invoke-SimulatedARI @{ Automation = $true; IncludeTags = $true; StorageAccount = 'account'; StorageContainer = 'container' }
        $Report.Other.Name | Sort-Object -Unique | Should -Be 'cdn1', 'fwpolicy1', 'gpt1'
        $Report.Overview['Other Resources'] | Should -Be 3
    }

    It 'keeps the worksheet when policy is skipped in non-Lite mode' {
        $Report = Invoke-SimulatedARI @{ SkipPolicy = $true; SkipAPIs = $false; Lite = $false }
        $Report.Other.Name | Sort-Object | Should -Be 'cdn1', 'fwpolicy1', 'gpt1'
        $Report.RestRequests | Should -Contain 'sub-id-a|Identities'
        $Report.RestRequests | Should -Not -Contain 'sub-id-a|PolicyAssign'
        $Report.Queries.Count | Should -Be 8
    }

    It 'keeps an empty inventory readable without creating Other Resources' {
        $Report = Invoke-SimulatedARI @{} 'Empty'
        $Report.Worksheets | Should -Contain 'Overview'
        $Report.Worksheets | Should -Not -Contain 'Other Resources'
        $Report.Total | Should -Match '\b0$'
    }
}
