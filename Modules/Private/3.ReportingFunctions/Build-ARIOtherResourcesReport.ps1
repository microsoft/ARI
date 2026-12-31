<#
.Synopsis
Module for the Other Resources Report

.DESCRIPTION
This script creates the 'Other Resources' sheet, a basic list of the resources that have no row in any inventory worksheet.

.Link
https://github.com/microsoft/ARI/Modules/Private/3.ReportingFunctions/Build-ARIOtherResourcesReport.ps1

.COMPONENT
This PowerShell Module is part of Azure Resource Inventory (ARI)

.NOTES
Version: 3.6.17
First Release Date: 24th Dec, 2026
Authors: ARI Contributors
#>

function Build-ARIOtherResourcesReport {
    Param($ReportCache, $File, $TableStyle, $InTag, $Resources, $Subscriptions, $FailedModules, $MaxRows = [OfficeOpenXml.ExcelPackage]::MaxRows)

    $Headers = @('Subscription', 'Resource Group', 'Name', 'Resource Type', 'Kind', 'Location', 'Resource ID')
    if ($InTag) { $Headers += 'Tag Name', 'Tag Value' }
    $Headers += 'Resource U'

    $SubscriptionNames = @{}
    foreach ($Subscription in $Subscriptions) { $SubscriptionNames[[string]$Subscription.id] = $Subscription.name }

    $Excel = $null
    $Sheet = $null
    $Page = 0
    $Rows = [System.Collections.Generic.List[object[]]]::new()

    function Complete-OtherResourcesSheet {
        if ($Rows.Count) { $null = $Sheet.Cells[$NextRow, 1].LoadFromArrays($Rows); $Rows.Clear() }
        # The second part of the table name is the resource count shown in Overview.
        $Table = $Sheet.Tables.Add($Sheet.Dimension, "OtherResTable_${ResourceCount}_$Page")
        $Table.TableStyle = $TableStyle
        $Sheet.Column($Headers.Count).Style.Numberformat.Format = '0'
        if (!$env:NoAutoSize)
            {
                Set-ExcelRange -Worksheet $Sheet -Range $Sheet.Cells[1, 1, [Math]::Min(100, $Sheet.Dimension.End.Row), $Headers.Count] -AutoSize
            }
    }

    try
        {
            Get-ARIUnlistedResources -Resources $Resources -ReportCache $ReportCache -FailedModules $FailedModules | ForEach-Object {
                $Resource = $_
                $Tags = @(
                    if ($InTag -and $null -ne $Resource.tags)
                        {
                            if ($Resource.tags -is [System.Collections.IDictionary]) { $Resource.tags.GetEnumerator() }
                            else { $Resource.tags.PSObject.Properties }
                        }
                )
                if (!$Tags.Count) { $Tags = @($null) }
                if ($Tags.Count -ge $MaxRows) { throw "Tags for '$($Resource.id)' exceed the worksheet row limit." }

                if (!$Sheet -or $NextRow + $Rows.Count + $Tags.Count - 1 -gt $MaxRows)
                    {
                        if ($Sheet) { Complete-OtherResourcesSheet }
                        if (!$Excel) { $Excel = Open-ExcelPackage -Path $File -Create -ErrorAction Stop }
                        $Page++
                        $SheetName = if ($Page -eq 1) { 'Other Resources' } else { "Other Resources $Page" }
                        $Sheet = $Excel.Workbook.Worksheets.Add($SheetName)
                        $null = $Sheet.Cells[1, 1].LoadFromArrays([object[][]](,$Headers))
                        $NextRow = 2
                        $ResourceCount = 0
                    }

                $SubscriptionId = [string]$Resource.subscriptionId
                $SubscriptionName = $SubscriptionNames[$SubscriptionId]
                if (!$SubscriptionName) { $SubscriptionName = $SubscriptionId }
                $ResourceCount++
                $ResourceU = 1
                foreach ($Tag in $Tags)
                    {
                        $Values = @($SubscriptionName, $Resource.resourceGroup, $Resource.name, $Resource.type, $Resource.kind, $Resource.location, $Resource.id)
                        if ($InTag)
                            {
                                $TagName = if ($Tag -is [System.Collections.DictionaryEntry]) { $Tag.Key } else { $Tag.Name }
                                $Values += [string]$TagName, [string]$Tag.Value
                            }
                        $Rows.Add($Values + $ResourceU)
                        $ResourceU = 0
                    }
                if ($Rows.Count -ge 4096)
                    {
                        # Write values directly: Export-Excel interprets some text as formulas or numbers.
                        $null = $Sheet.Cells[$NextRow, 1].LoadFromArrays($Rows)
                        $NextRow += $Rows.Count
                        $Rows.Clear()
                    }
            }
            if ($Sheet)
                {
                    Complete-OtherResourcesSheet
                    $Excel.Save()
                }
        }
    finally
        {
            if ($Excel) { $Excel.Dispose() }
        }
}
