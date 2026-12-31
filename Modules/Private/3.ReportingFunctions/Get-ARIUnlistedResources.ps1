<#
.Synopsis
Collects the resources that have no row in any inventory worksheet.

.DESCRIPTION
Every inventory module writes a resource ID in the 'ID' field of its rows.
Compare those IDs with the already collected Resource Graph records to find resources that do
not have a detailed row. Rows of FailedModules do not count because those modules did not save
their own worksheet during this run.

.Link
https://github.com/microsoft/ARI/Modules/Private/3.ReportingFunctions/Get-ARIUnlistedResources.ps1

.COMPONENT
This PowerShell Module is part of Azure Resource Inventory (ARI).

.NOTES
Version: 3.6.17
First Release Date: 24th Dec, 2026
Authors: ARI Contributors
#>

function Get-ARIUnlistedResources {
    Param($Resources, $ReportCache, $FailedModules)

    # Types that are never listed. Add a type here to keep it out of the worksheet.
    $SkipTypes = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
        # Operational records, not inventory resources
        'Microsoft.Advisor/advisorScore'
        'Microsoft.Consumption/reservationRecommendations'
        'Microsoft.ResourceHealth/events'
        'Microsoft.Support/supportTickets'
    ), [System.StringComparer]::OrdinalIgnoreCase)

    # IDs that already have a row, plus the ones added below, so no resource is listed twice
    $ListedIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($CacheFile in (Get-ChildItem -LiteralPath $ReportCache -Filter '*.json' -File -ErrorAction Stop))
        {
            $CacheData = [System.IO.File]::ReadAllText($CacheFile.FullName) | ConvertFrom-Json -ErrorAction Stop
            foreach ($Module in $CacheData.PSObject.Properties)
                {
                    if ($FailedModules -contains ($CacheFile.BaseName + '/' + $Module.Name)) { continue }
                    foreach ($Row in $Module.Value)
                        {
                            if ($Row.ID) { $null = $ListedIds.Add([string]$Row.ID) }
                        }
                }
            Remove-Variable -Name CacheData
        }

    foreach ($Resource in $Resources)
        {
            $Type = [string]$Resource.type
            if (!$Type -or !$Resource.id -or $Type -like 'ARI/*' -or $SkipTypes.Contains($Type)) { continue }
            if ($ListedIds.Add([string]$Resource.id)) { $Resource }
        }
}
