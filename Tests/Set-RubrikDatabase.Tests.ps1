Remove-Module -Name 'Rubrik' -ErrorAction 'SilentlyContinue'
Import-Module -Name './Rubrik/Rubrik.psd1' -Force

foreach ( $privateFunctionFilePath in ( Get-ChildItem -Path './Rubrik/Private' | Where-Object extension -eq '.ps1').FullName  ) {
    . $privateFunctionFilePath
}

Describe -Name 'Public/Set-RubrikDatabase' -Tag 'Public', 'Set-RubrikDatabase' -Fixture {
    #region init
    $global:rubrikConnection = @{
        id      = 'test-id'
        userId  = 'test-userId'
        token   = 'test-token'
        server  = 'test-server'
        header  = @{ 'Authorization' = 'Bearer test-authorization' }
        time    = (Get-Date)
        api     = 'v1'
        version = '4.0.5'
    }
    #endregion

    Context -Name 'Parameters' {
        Mock -CommandName Test-RubrikConnection -Verifiable -ModuleName 'Rubrik' -MockWith {}
        Mock -CommandName Test-RubrikSLA -Verifiable -ModuleName 'Rubrik' -MockWith {
            @{ 'slaid' = '12345678-1234-abcd-8910-1234567890ab' }
        }
        Mock -CommandName Submit-Request -Verifiable -ModuleName 'Rubrik' -MockWith {
            $response = '{
                "effectiveSlaDomainId": "12345678-1234-abcd-8910-1234567890ab",
                "primaryClusterId": "12345678-1234-abcd-8910-1234567890ab",
                "instanceName": "MSSQLSERVER",
                "unprotectableReasons": [],
                "configuredSlaDomainId": "12345678-1234-abcd-8910-1234567890ab",
                "isLogShippingSecondary": false,
                "effectiveSlaDomainName": "Gold",
                "instanceId": "MssqlInstance:::12345678-1234-abcd-8910-1234567890ab",
                "recoveryModel": "FULL",
                "id": "MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab",
                "state": "ONLINE",
                "configuredSlaDomainName": "Gold",
                "replicas": [],
                "slaAssignment": "Direct",
                "rootProperties": {
                    "rootType": "Host",
                    "rootId": "Host:::12345678-1234-abcd-8910-1234567890ab",
                    "rootName": "sqlserver.example.us"
                },
                "logBackupRetentionHours": 24,
                "isRelic": false,
                "name": "ExampleDB1",
                "logBackupFrequencyInSeconds": 300
            }'
            return ConvertFrom-Json $response
        }
        It -Name 'Verify results match expected values' -Test {
            $results = Set-RubrikDatabase -ID 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -SLA 'Gold' -Confirm:$false
            $results.Name | Should -BeExactly 'ExampleDB1'
            $results.effectiveSlaDomainName | Should -BeExactly 'Gold'
            $results.effectiveSlaDomainId | Should -BeExactly '12345678-1234-abcd-8910-1234567890ab'
            $results.configuredSlaDomainName | Should -BeExactly 'Gold'
            $results.configuredSlaDomainId | Should -BeExactly '12345678-1234-abcd-8910-1234567890ab'
            $results.instanceName | Should -BeExactly 'MSSQLSERVER'
        }
        Assert-VerifiableMock
        Assert-MockCalled -CommandName Test-RubrikConnection -ModuleName 'Rubrik' -Times 1
        Assert-MockCalled -CommandName Test-RubrikSLA -ModuleName 'Rubrik' -Times 1
        Assert-MockCalled -CommandName Submit-Request -ModuleName 'Rubrik' -Times 1
    }

    Context -Name 'Backup scripts without other settings' {
        Mock -CommandName Test-RubrikConnection -Verifiable -ModuleName 'Rubrik' -MockWith {}
        Mock -CommandName Submit-Request -Verifiable -ModuleName 'Rubrik' -MockWith {
            [pscustomobject]@{
                'id'   = 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab'
                'name' = 'ExampleDB1'
            }
        }
        It -Name 'Sends preBackupScript when only pre script parameters are given' -Test {
            Set-RubrikDatabase -id 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -PreScriptPath 'C:\Rubrik_Scripts\pre.bat' -PreScriptErrorAction 'continue' -PreTimeoutMs 300 -Confirm:$false -ErrorAction Stop |
                Out-Null
            Assert-MockCalled -CommandName Submit-Request -ModuleName 'Rubrik' -Exactly 1 -Scope It -ParameterFilter {
                $request = $body | ConvertFrom-Json
                $request.preBackupScript.scriptPath -eq 'C:\Rubrik_Scripts\pre.bat' -and
                $request.preBackupScript.scriptErrorAction -eq 'continue' -and
                $request.preBackupScript.timeoutMs -eq 300
            }
        }
        It -Name 'Sends postBackupScript when only post script parameters are given' -Test {
            Set-RubrikDatabase -id 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -PostScriptPath 'C:\Rubrik_Scripts\post.bat' -PostScriptErrorAction 'abort' -PostTimeoutMs 600 -Confirm:$false -ErrorAction Stop |
                Out-Null
            Assert-MockCalled -CommandName Submit-Request -ModuleName 'Rubrik' -Exactly 1 -Scope It -ParameterFilter {
                $request = $body | ConvertFrom-Json
                $request.postBackupScript.scriptPath -eq 'C:\Rubrik_Scripts\post.bat' -and
                $request.postBackupScript.scriptErrorAction -eq 'abort' -and
                $request.postBackupScript.timeoutMs -eq 600
            }
        }
        It -Name 'Sends an empty preBackupScript when only -DisablePreBackupScript is given' -Test {
            Set-RubrikDatabase -id 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -DisablePreBackupScript -Confirm:$false -ErrorAction Stop |
                Out-Null
            Assert-MockCalled -CommandName Submit-Request -ModuleName 'Rubrik' -Exactly 1 -Scope It -ParameterFilter {
                $request = $body | ConvertFrom-Json
                $request.PSObject.Properties.Name -contains 'preBackupScript' -and
                $null -eq $request.preBackupScript.scriptPath
            }
        }
        It -Name 'Sends an empty postBackupScript when only -DisablePostBackupScript is given' -Test {
            Set-RubrikDatabase -id 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -DisablePostBackupScript -Confirm:$false -ErrorAction Stop |
                Out-Null
            Assert-MockCalled -CommandName Submit-Request -ModuleName 'Rubrik' -Exactly 1 -Scope It -ParameterFilter {
                $request = $body | ConvertFrom-Json
                $request.PSObject.Properties.Name -contains 'postBackupScript' -and
                $null -eq $request.postBackupScript.scriptPath
            }
        }
    }

    Context -Name 'Parameter Validation' {
        It -Name 'Parameter ID cannot be $null' -Test {
            { Set-RubrikDatabase -id $null } |
                Should -Throw "Cannot validate argument on parameter 'ID'"
        }
        It -Name 'Parameter ID cannot be empty' -Test {
            { Set-RubrikDatabase -id '' } |
                Should -Throw "Cannot validate argument on parameter 'ID'"
        }
        It -Name 'Parameters SLA and SLAID cannot be simultaneously used' -Test {
            { Restore-RubrikDatabase -Id 'MssqlDatabase:::12345678-1234-abcd-8910-1234567890ab' -SLA 'Gold' -SLAID '12345678-1234-abcd-8910-1234567890ab' } |
                Should -Throw "Parameter set cannot be resolved using the specified named parameters."
        }
    }
}