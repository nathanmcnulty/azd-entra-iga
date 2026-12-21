Set-StrictMode -Version Latest

function ConvertFrom-IgaRequestBody {
    param(
        [AllowNull()]
        [object]$Body
    )

    if ($null -eq $Body) {
        return $null
    }

    $invalidRequest = { throw [System.FormatException]::new('invalid_request_body') }

    if ($Body -is [string] -or $Body -is [byte[]] -or $Body -is [System.IO.Stream]) {
        try {
            $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
            if ($Body -is [byte[]]) {
                $text = $strictUtf8.GetString($Body)
            }
            elseif ($Body -is [System.IO.Stream]) {
                if ($Body.CanSeek) {
                    $Body.Position = 0
                }

                $reader = [System.IO.StreamReader]::new($Body, $strictUtf8, $true, 1024, $true)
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

            if ($text.Length -gt 0 -and $text[0] -eq [char]0xfeff) {
                $text = $text.Substring(1)
            }

            if ([string]::IsNullOrWhiteSpace($text)) {
                return $null
            }

            $document = [System.Text.Json.JsonDocument]::Parse($text, [System.Text.Json.JsonDocumentOptions]@{
                AllowTrailingCommas = $false
                CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
                MaxDepth = 20
            })
            try {
                if ($document.RootElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
                    & $invalidRequest
                }

                $criticalNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($name in @('planOnly', 'operatorSummary', 'notificationContract', 'runtimeValidationOnly', 'solutionIds', 'executionMode')) {
                    [void]$criticalNames.Add($name)
                }
                $seenCriticalNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($property in $document.RootElement.EnumerateObject()) {
                    if ($criticalNames.Contains($property.Name) -and -not $seenCriticalNames.Add($property.Name)) {
                        & $invalidRequest
                    }
                }
            }
            finally {
                $document.Dispose()
            }

            return $text | ConvertFrom-Json -Depth 20 -NoEnumerate
        }
        catch {
            if ($_.Exception -is [System.FormatException] -and $_.Exception.Message -ceq 'invalid_request_body') { throw }
            & $invalidRequest
        }
    }

    if ($Body -is [System.Collections.IDictionary] -or $Body -is [pscustomobject]) {
        return $Body
    }

    & $invalidRequest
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
