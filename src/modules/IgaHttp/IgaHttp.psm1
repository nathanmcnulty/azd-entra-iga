Set-StrictMode -Version Latest

function ConvertFrom-IgaRequestBody {
    param(
        [AllowNull()]
        [object]$Body
    )

    if ($null -eq $Body) {
        return $null
    }

    if ($Body -is [string] -or $Body -is [byte[]] -or $Body -is [System.IO.Stream]) {
        if ($Body -is [byte[]]) {
            $text = [System.Text.Encoding]::UTF8.GetString($Body)
        }
        elseif ($Body -is [System.IO.Stream]) {
            if ($Body.CanSeek) {
                $Body.Position = 0
            }

            $reader = [System.IO.StreamReader]::new($Body, [System.Text.Encoding]::UTF8, $true, 1024, $true)
            try {
                $text = $reader.ReadToEnd()
            }
            finally {
                $reader.Dispose()
                if ($Body.CanSeek) {
                    $Body.Position = 0
                }
            }
        }
        else {
            $text = [string]$Body
        }

        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }

        return $text | ConvertFrom-Json -Depth 20
    }

    if ($Body.PSObject.Properties.Name -contains 'planOnly' -or $Body.PSObject.Properties.Name -contains 'solutionIds' -or $Body.PSObject.Properties.Name -contains 'executionMode') {
        return $Body
    }

    $json = $Body | ConvertTo-Json -Depth 20 -Compress
    if ([string]::IsNullOrWhiteSpace($json) -or $json -eq 'null') {
        return $null
    }

    $json | ConvertFrom-Json -Depth 20
}

function New-IgaSanitizedErrorResponse {
    param(
        [Parameter(Mandatory)]
        [string]$ErrorId
    )

    [pscustomobject]@{
        error = 'reconciliation_failed'
        errorId = $ErrorId
        message = 'The reconciliation request failed. Review Function logs using the errorId.'
    }
}

Export-ModuleMember -Function ConvertFrom-IgaRequestBody, New-IgaSanitizedErrorResponse
