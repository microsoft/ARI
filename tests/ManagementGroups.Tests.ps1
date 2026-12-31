BeforeAll {
    . "$PSScriptRoot/../Modules/Private/1.ExtractionFunctions/Get-ARIManagementGroups.ps1"
    function Search-AzGraph { [CmdletBinding()] Param($Query, $First) }
}

Describe 'Management group membership' {
    BeforeEach {
        Mock Search-AzGraph { [pscustomobject]@{ subscriptionId = 'sub-a'; name = 'shared' } }
    }

    It 'selects only the member when display names match' {
        $Subscriptions = @(
            [pscustomobject]@{ id = 'sub-a'; name = 'shared' }
            [pscustomobject]@{ id = 'sub-b'; name = 'shared' }
        )
        (Get-ARIManagementGroups 'example' $Subscriptions).id | Should -Be 'sub-a'
    }

    It 'keeps a renamed subscription' {
        (Get-ARIManagementGroups 'example' ([pscustomobject]@{ id = 'sub-a'; name = 'new' })).name | Should -Be 'new'
    }

    It 'stops when no selected subscription belongs to the group' {
        { Get-ARIManagementGroups 'example' ([pscustomobject]@{ id = 'sub-b'; name = 'shared' }) } |
            Should -Throw '*None of the selected subscriptions*'
    }
}
