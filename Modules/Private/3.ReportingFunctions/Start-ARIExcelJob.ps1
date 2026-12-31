<#
.Synopsis
Module for Excel Job Processing

.DESCRIPTION
This script processes inventory modules and builds the Excel report.

.Link
https://github.com/microsoft/ARI/Modules/Private/3.ReportingFunctions/Start-ARIExcelJob.ps1

.COMPONENT
This PowerShell Module is part of Azure Resource Inventory (ARI)

.NOTES
Version: 3.6.0
First Release Date: 15th Oct, 2024
Authors: Claudio Merola
#>

function Start-ARIExcelJob {
    Param($ReportCache, $File, $TableStyle, $FailedModules)

    function Read-WorkbookPart {
        Param($Zip, $Name)
        $Entry = $Zip.GetEntry($Name)
        if (!$Entry) { throw "Missing workbook part '$Name'." }
        $Reader = [System.IO.StreamReader]::new($Entry.Open())
        try { return [xml]$Reader.ReadToEnd() }
        finally { $Reader.Dispose() }
    }

    function Get-SavedSheetNames {
        $Names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        if (!(Test-Path -LiteralPath $File)) { return ,$Names }
        $Zip = $null
        try
            {
                $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($File)
                $Zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
                $Workbook = Read-WorkbookPart $Zip 'xl/workbook.xml'
                $Relationships = Read-WorkbookPart $Zip 'xl/_rels/workbook.xml.rels'
                if (!$Workbook.workbook.sheets -or !$Relationships.Relationships)
                    {
                        throw 'Invalid workbook worksheet list.'
                    }
                $Targets = @{}
                foreach ($Relationship in $Relationships.Relationships.Relationship)
                    {
                        $Targets[$Relationship.Id] = $Relationship.Target
                    }
                foreach ($Sheet in $Workbook.workbook.sheets.sheet)
                    {
                        $Id = $Sheet.GetAttribute('id', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships')
                        $Target = $Targets[$Id]
                        $Part = if ($Target -like '/*') { $Target.Substring(1) } else { "xl/$Target" }
                        if (!$Target -or !$Zip.GetEntry($Part))
                            {
                                throw "Missing worksheet part for '$($Sheet.name)'."
                            }
                        $null = $Names.Add($Sheet.name)
                    }
            }
        catch { throw "Cannot verify worksheets in report '$File': $($_.Exception.Message)" }
        finally { if ($Zip) { $Zip.Dispose() } }
        return ,$Names
    }

    function Get-ModuleSheetName {
        Param($ModuleScript)
        # Inventory modules pass a literal or a variable assigned a literal to Export-Excel.
        $Exports = $ModuleScript.Ast.FindAll({
            param($Node)
            $Node -is [System.Management.Automation.Language.CommandAst] -and $Node.GetCommandName() -eq 'Export-Excel'
        }, $true)
        if ($Exports.Count -ne 1) { return }
        $Elements = $Exports[0].CommandElements
        for ($i = 1; $i -lt $Elements.Count; $i++)
            {
                if ($Elements[$i].ParameterName -ne 'WorksheetName') { continue }
                $Name = $Elements[$i].Argument
                if (!$Name -and $i + 1 -lt $Elements.Count) { $Name = $Elements[$i + 1] }
                if ($Name -is [System.Management.Automation.Language.VariableExpressionAst])
                    {
                        $Variable = $Name.VariablePath.UserPath
                        $Assignments = $ModuleScript.Ast.FindAll({
                            param($Node)
                            $Node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $Node.Left.VariablePath.UserPath -eq $Variable
                        }, $true)
                        if ($Assignments.Count -ne 1) { return }
                        $Name = $Assignments[0].Right.Expression
                    }
                if ($Name -is [System.Management.Automation.Language.StringConstantExpressionAst]) { return $Name.Value }
                return
            }
    }

    $ParentPath = (get-item $PSScriptRoot).parent.parent
    $InventoryModulesPath = Join-Path $ParentPath 'Public' 'InventoryModules'
    $ModuleFolders = Get-ChildItem -Path $InventoryModulesPath -Directory

    Write-Progress -activity 'Azure Inventory' -Status "68% Complete." -PercentComplete 68 -CurrentOperation "Starting the Report Loop.."

    $ModulesCount = [string](Get-ChildItem -Path $InventoryModulesPath -Recurse -Filter "*.ps1").count

    Write-Output 'Starting to Build Excel Report.'
    Write-Host 'Supported Resource Types: ' -NoNewline -ForegroundColor Green
    Write-Host $ModulesCount -ForegroundColor Cyan

    $Lops = $ModulesCount
    $ReportCounter = 0
    $SavedSheets = Get-SavedSheetNames

    Foreach ($ModuleFolder in $ModuleFolders)
        {
            $CacheData = $null
            $ModulePath = Join-Path $ModuleFolder.FullName '*.ps1'
            $ModuleFiles = Get-ChildItem -Path $ModulePath

            $CacheFiles = Get-ChildItem -Path $ReportCache -Recurse
            $JSONFileName = ($ModuleFolder.Name + '.json')
            $CacheFile = $CacheFiles | Where-Object { $_.Name -like "*$JSONFileName" }

            if ($CacheFile)
                {
                    $CacheFileContent = New-Object System.IO.StreamReader($CacheFile.FullName)
                    $CacheData = $CacheFileContent.ReadToEnd()
                    $CacheFileContent.Dispose()
                    $CacheData = $CacheData | ConvertFrom-Json
                }

            Foreach ($Module in $ModuleFiles)
                {
                    $c = (($ReportCounter / $Lops) * 100)
                    $c = [math]::Round($c)
                    Write-Progress -Id 1 -activity "Building Report" -Status "$c% Complete." -PercentComplete $c

                    $ModuleFileContent = New-Object System.IO.StreamReader($Module.FullName)
                    $ModuleData = $ModuleFileContent.ReadToEnd()
                    $ModuleFileContent.Dispose()
                    $ModName = $Module.Name.replace(".ps1","")

                    $SmaResources = $CacheData.$ModName

                    $ModuleResourceCount = $SmaResources.count

                    if ($ModuleResourceCount -gt 0)
                    {
                        Write-Debug ((get-date -Format 'yyyy-MM-dd_HH_mm_ss')+' - '+"Running Module: '$ModName'. Excel Rows: $ModuleResourceCount")

                        $ScriptBlock = [Scriptblock]::Create($ModuleData)
                        $SheetName = Get-ModuleSheetName $ScriptBlock
                        $Failure = if (!$SheetName)
                            {
                                'No worksheet name could be determined from the module.'
                            }
                        elseif ($SavedSheets.Contains($SheetName))
                            {
                                "Worksheet '$SheetName' already exists and was left unchanged."
                            }
                        if (!$Failure)
                            {
                                $ExportError = $null
                                try
                                    {
                                        Invoke-Command -ScriptBlock $ScriptBlock -ArgumentList $PSScriptRoot, $null, $InTag, $null, $null, 'Reporting', $file, $SmaResources, $TableStyle, $null
                                    }
                                catch
                                    {
                                        if ($ErrorActionPreference -eq 'Stop') { throw }
                                        $ExportError = $_.Exception.Message
                                    }
                                $SavedSheets = Get-SavedSheetNames
                                if (!$SavedSheets.Contains($SheetName))
                                    {
                                        $Failure = "Worksheet '$SheetName' was not saved."
                                        if ($ExportError) { $Failure += " $ExportError" }
                                    }
                                elseif ($ExportError)
                                    {
                                        Write-Warning "Module '$ModName' saved '$SheetName' but did not finish: $ExportError"
                                    }
                            }
                        if ($Failure)
                            {
                                Write-Warning "Module '$ModName': $Failure Resources without another detailed row can appear in Other Resources."
                                if ($null -ne $FailedModules) { $FailedModules.Add($ModuleFolder.Name + '/' + $ModName) }
                            }
                    }

                    $ReportCounter ++

                }
                Remove-Variable -Name CacheData
                Remove-Variable -Name SmaResources
                Clear-ARIMemory
        }
        Write-Progress -Id 1 -activity "Building Report" -Status "100% Complete." -Completed
    }