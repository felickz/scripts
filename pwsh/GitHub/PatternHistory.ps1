# Functions shared by the counter, scheduled tracker and manual fallback.
$PatternGist = '9688dd0f5182cab22386efecfa41eb74'

function Get-PartnerRows($Rows) {
    $index = [ordered]@{}
    foreach ($row in ($Rows | Sort-Object SecretType,Provider)) {
        $key = "$($row.Provider) / $($row.SecretType)" -replace '</?br\s*/?>', ''
        $index[$key] = "Push protection: $($row.HasPushProtection) | Validity check: $($row.HasValidityCheck) | Extended metadata: $($row.HasExtendedMetadata) | Base64: $($row.Base64Supported) | Variants: $($row.HasVariants)"
    }
    return $index
}

function Get-AdoRows($Rows) {
    $index = [ordered]@{}
    foreach ($row in ($Rows | Sort-Object RuleID,TokenName)) {
        $key = "$($row.RuleID) / $($row.TokenName)"
        $index[$key] = "Push protection: $($row.PushProtection) | Validity check: $($row.ValidityChecking) | User alerts: $($row.UserAlerts)"
    }
    return $index
}

function Compare-PatternRows($Before, $After) {
    foreach ($key in $After.Keys) {
        if (!$Before.Contains($key)) {
            "- **Patterns Added**: ``$key`` — $($After[$key])"
        } elseif ($Before[$key] -cne $After[$key]) {
            $oldFields = $Before[$key] -split ' \| '
            $newFields = $After[$key] -split ' \| '
            $edits = for ($i = 0; $i -lt $newFields.Count; $i++) {
                if ($oldFields[$i] -cne $newFields[$i]) {
                    "$($oldFields[$i]) → $(($newFields[$i] -split ': ',2)[-1])"
                }
            }
            "- **Features Updated**: ``$key`` — $($edits -join ', ')"
        }
    }
    foreach ($key in $Before.Keys) {
        if (!$After.Contains($key)) { "- **Patterns Removed**: ``$key``" }
    }
}

function Get-PatternChanges($Before, $After, $PreviousCounts = @{}) {
    $groups = [ordered]@{GitHub='GitHub Pattern Docs'; ADO='ADO Provider Table'; NonProvider='ADO Non-Provider Table'}
    "### Changes Detected — $(Get-Date -AsUTC -Format yyyy-MM-dd)"
    foreach ($group in $groups.Keys) {
        ""
        "#### $($groups[$group])"
        $changes = @(
            if ($null -ne $Before[$group]) {
                Compare-PatternRows $Before[$group] $After[$group]
            } else {
                $count = $PreviousCounts[$group]
                if ($count) { "- Published count: $count → $($After[$group].Count)" }
                '- Previous item list unavailable. This snapshot starts item-level tracking.'
            }
            if ($group -eq 'GitHub') {
                foreach ($kind in 'Generic','AI','GHES') {
                    if ($null -eq $Before[$kind]) { continue }
                    foreach ($item in $After[$kind]) {
                        if ($item -cnotin $Before[$kind]) { "- **$kind added**: $item" }
                    }
                    foreach ($item in $Before[$kind]) {
                        if ($item -cnotin $After[$kind]) { "- **$kind removed**: $item" }
                    }
                }
            }
        )
        if ($changes.Count) { $changes } else { '- ⏸️ No changes detected' }
    }
}

function Get-InventoryId($Snapshot) {
    $json = ConvertTo-Json -InputObject $Snapshot -Depth 8 -Compress
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json))).ToLowerInvariant()
}

function Get-LastPatternComment {
    $last = $null
    for ($page=1; ; $page++) {
        $comments = Invoke-RestMethod "https://api.github.com/gists/$PatternGist/comments?per_page=100&page=$page"
        foreach ($entry in $comments) {
            if ($entry.user.login -eq 'felickz' -and $entry.body.StartsWith('# GitHub')) { $last = $entry }
        }
        if ($comments.Count -lt 100) { break }
    }
    if (!$last) { throw 'Could not verify the latest tracker comment.' }
    return $last
}

function Add-PatternComment([string]$Body) {
    if ($Body.Length -gt 65536) { throw 'Gist comment exceeds 65536 characters.' }
    @{body=$Body} | ConvertTo-Json -Compress | gh api --method POST "gists/$PatternGist/comments" --input - --silent
    if ($LASTEXITCODE -ne 0) { throw "Gist append failed ($LASTEXITCODE)." }
}
