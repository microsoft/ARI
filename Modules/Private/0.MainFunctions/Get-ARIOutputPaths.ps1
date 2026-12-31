# Keep the report and diagram on the same timestamp and collision suffix.
function Get-ARIOutputPaths {
    Param($DefaultPath, $ReportName)

    $ReportTime = Get-Date -Format 'yyyy-MM-dd_HH_mm'
    $Run = 1
    do {
        $Suffix = if ($Run -gt 1) { "_$Run" } else { '' }
        $File = Join-Path $DefaultPath "${ReportName}_Report_${ReportTime}${Suffix}.xlsx"
        $DDFile = Join-Path $DefaultPath "${ReportName}_Diagram_${ReportTime}${Suffix}.xml"
        $Run++
    } while ((Test-Path -LiteralPath $File) -or (Test-Path -LiteralPath $DDFile))

    [pscustomobject]@{ Report = $File; Diagram = $DDFile }
}
