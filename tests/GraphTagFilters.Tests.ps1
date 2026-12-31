BeforeAll {
    . "$PSScriptRoot/../Modules/Private/1.ExtractionFunctions/Start-ARIGraphExtraction.ps1"
    function Invoke-ARIInventoryLoop {
        param($GraphQuery, $FSubscri, $LoopName)
        $Queries[$LoopName] = $GraphQuery
    }
}

Describe 'Resource Graph tag filters' {
    BeforeEach {
        $Queries = @{}
        $Scope = @{ Subscriptions = [pscustomobject]@{ id = 'sub-a' }; SubscriptionID = 'sub-a' }
    }

    It 'applies both filters to the same tag alongside resource group scope and retains all tags' {
        $null = Start-ARIGraphExtraction @Scope -ResourceGroup @('group') -TagKey @('ENV') -TagValue @('test') -IncludeTags ([switch]$true)
        foreach ($Name in 'Resources', 'Network Resources', 'SupportTickets', 'Backup Items', 'Subscriptions and Resource Groups') {
            $Query = $Queries[$Name]
            $Query | Should -Match ([regex]::Escape("resourceGroup in~ ('group')"))
            $Query | Should -Match 'mv-expand matchedTag = tags'
            $Query | Should -Match 'tagKey in~ \("ENV"\).*tagValue in~ \("test"\)'
            $Query | Should -Match 'extendedLocation,tags'
        }
    }

    It 'accepts quoted values without a key and collapses multiple matches' {
        $null = Start-ARIGraphExtraction @Scope -TagValue @("it's tagged", 'a"b')
        $Queries.Resources | Should -Not -Match 'where tagKey'
        $Queries.Resources | Should -Match ([regex]::Escape('tagValue in~ ("it''s tagged","a\"b")'))
        $Queries.Resources | Should -Match 'summarize arg_max\(tagKey, \*\) by id'
    }

    It 'matches multiple keys without requiring a value on resources' {
        $null = Start-ARIGraphExtraction @Scope -TagKey @('env', 'owner')
        $Queries.Resources | Should -Match 'tagKey in~ \("env","owner"\)'
        $Queries.Resources | Should -Not -Match 'where tagValue'
        $Queries.Resources | Should -Match 'summarize arg_max'
    }

    It 'keeps untagged session hosts only for matching pools and produces AVD rows (<Filter>)' -TestCases @(
        @{ Filter = 'key'; Options = @{ TagKey = 'ENV' } }
        @{ Filter = 'value'; Options = @{ TagValue = 'test' } }
        @{ Filter = 'pair'; Options = @{ TagKey = 'env'; TagValue = 'test'; IncludeTags = [switch]$true } }
    ) {
        $PoolId = '/subscriptions/sub-a/resourceGroups/group/providers/Microsoft.DesktopVirtualization/hostPools/pool'
        $Pool = [pscustomobject]@{
            type = 'microsoft.desktopvirtualization/hostpools'; id = $PoolId; name = 'pool'
            subscriptionId = 'sub-a'; tags = [pscustomobject]@{ env = 'test' }
        }
        $HostType = 'microsoft.desktopvirtualization/hostpools/sessionhosts'
        $Hosts = @(
            [pscustomobject]@{ type = $HostType; id = "$($PoolId.ToLowerInvariant())/sessionHosts/one.example"; name = 'one.example'; properties = @{ status = 'Available' } }
            [pscustomobject]@{ type = $HostType; id = "$PoolId/sessionHosts/two.example"; name = 'two.example'; properties = @{ status = 'Busy' } }
            [pscustomobject]@{ type = $HostType; id = "${PoolId}2/sessionHosts/outside.example"; name = 'outside.example' }
        )
        function Invoke-ARIInventoryLoop {
            param($GraphQuery, $FSubscri, $LoopName)
            $Queries[$LoopName] = $GraphQuery
            if ($LoopName -eq 'Resources') { $Pool }
            if ($LoopName -eq 'Virtual Desktop' -and $GraphQuery -notmatch 'isnotempty\(tags\)') { $Hosts }
        }

        $Result = Start-ARIGraphExtraction @Scope @Options -ResourceGroup @('group')
        $Rows = @(& "$PSScriptRoot/../Modules/Public/InventoryModules/Compute/AVD.ps1" -Task Processing -Resources $Result.Resources -Sub $Scope.Subscriptions)
        $Rows.'Host Status' | Should -Be 'Available', 'Busy'
        $Result.Resources.name | Should -Be 'pool', 'one.example', 'two.example'
        $Queries['Virtual Desktop'] | Should -Match ([regex]::Escape("resourceGroup in~ ('group')"))
    }

    It 'keeps other desktop resources only when the same tag matches and honors IncludeTags (<Include>)' -TestCases @(
        @{ Include = $true }
        @{ Include = $false }
    ) {
        function Invoke-ARIInventoryLoop {
            param($GraphQuery, $FSubscri, $LoopName)
            if ($LoopName -eq 'Virtual Desktop') {
                $GraphQuery | Should -Match 'extendedLocation,tags'
                [pscustomobject]@{ name = 'match'; tags = [pscustomobject]@{ env = 'Test'; owner = 'team' } }
                [pscustomobject]@{ name = 'dictionary'; tags = @{ env = 'test' } }
                [pscustomobject]@{ name = 'split'; tags = [pscustomobject]@{ env = 'prod'; owner = 'test' } }
                [pscustomobject]@{ name = 'orphan'; type = 'microsoft.desktopvirtualization/hostpools/sessionhosts'; id = '/missing/sessionHosts/one' }
            }
        }
        $Result = Start-ARIGraphExtraction @Scope -TagKey 'ENV' -TagValue 'test' -IncludeTags ([switch]$Include)
        $Result.Resources.name | Should -Be 'match', 'dictionary'
        if ($Include) { $Result.Resources[0].tags.owner | Should -Be 'team' }
        else { foreach ($Item in $Result.Resources) { $Item.PSObject.Properties.Name | Should -Not -Contain 'tags' } }
    }

    It 'does not restrict desktop resources without a tag filter' {
        function Invoke-ARIInventoryLoop {
            param($GraphQuery, $FSubscri, $LoopName)
            if ($LoopName -eq 'Virtual Desktop') {
                [pscustomobject]@{ name = 'one'; type = 'microsoft.desktopvirtualization/hostpools/sessionhosts'; id = '/pool/sessionHosts/one' }
            }
        }
        (Start-ARIGraphExtraction @Scope).Resources.name | Should -Be 'one'
    }
}
