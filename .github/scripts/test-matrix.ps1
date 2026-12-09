param(
    [Parameter(Mandatory)][string]$Org,
    [Parameter(Mandatory)][string]$Project,
    [Parameter(Mandatory)][string]$Repo,
    [string]$WorkItemId,
    [string]$Clone
)

$ErrorActionPreference = 'Continue'
$results = @()

function Test-Az([string]$Name, [scriptblock]$Cmd, [switch]$ExpectFail) {
    $out = & $Cmd 2>&1 | Out-String
    $ok = ($LASTEXITCODE -eq 0)
    if ($ExpectFail) { $ok = -not $ok }
    $detail = ($out.Trim() -split "`r?`n" | Select-Object -First 1)
    if ($detail.Length -gt 100) { $detail = $detail.Substring(0, 100) }
    $script:results += [pscustomobject]@{ Shell = "PS $($PSVersionTable.PSVersion)"; Check = $Name; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Detail = $detail }
}

Test-Az 'project show' { az devops project show --project $Project --organization $Org --query name -o tsv }
Test-Az 'repos list' { az repos list --project $Project --organization $Org --query "[0].name" -o tsv }
Test-Az 'repos show' { az repos show --repository $Repo --project $Project --organization $Org --query defaultBranch -o tsv }
Test-Az 'repos pr list' { az repos pr list --repository $Repo --status active --top 3 --project $Project --organization $Org --query "[0].id" -o tsv }
Test-Az 'pipelines list' { az pipelines list --project $Project --organization $Org --query "[0].id" -o tsv }
Test-Az 'pipelines runs list' { az pipelines runs list --top 3 --project $Project --organization $Org --query "[0].id" -o tsv }
Test-Az 'devops invoke' { az devops invoke --area core --resource projects --organization $Org --query "count" -o tsv }
Test-Az 'boards query' { az boards query --wiql "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = '$Project' AND [System.ChangedDate] >= @today - 90" --project $Project --organization $Org --query "[0].id" -o tsv }
if (-not $WorkItemId) {
    # WIQL needs the literal project name; @project silently returns nothing
    $WorkItemId = (az boards query --wiql "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = '$Project' AND [System.ChangedDate] >= @today - 90" --project $Project --organization $Org --query "[0].id" -o tsv 2>$null | Select-Object -First 1)
}
if ($WorkItemId) {
    Test-Az 'boards work-item show' { az boards work-item show --id $WorkItemId --organization $Org --query id -o tsv }
} else {
    $results += [pscustomobject]@{ Shell = "PS $($PSVersionTable.PSVersion)"; Check = 'boards work-item show'; Result = 'SKIP'; Detail = 'no work item found in project' }
}
if ($Clone) {
    Push-Location $Clone
    Test-Az 'repos list --detect (git.py)' { az repos list --detect true --query "[0].name" -o tsv }
    Pop-Location
}
Test-Az 'negative: unknown host rejected' { az repos list --organization https://unknown-host.invalid --project x } -ExpectFail

$results | Format-Table -AutoSize -Wrap | Out-String -Width 200
