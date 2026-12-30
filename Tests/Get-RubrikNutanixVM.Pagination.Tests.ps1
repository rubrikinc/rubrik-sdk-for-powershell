Remove-Module -Name 'Rubrik' -ErrorAction 'SilentlyContinue'
Import-Module -Name './Rubrik/Rubrik.psd1' -Force

Describe -Name 'Public/Get-RubrikNutanixVM pagination' -Tag 'Public', 'Get-RubrikNutanixVM' -Fixture {
    BeforeAll {
        $previousConnection = $global:rubrikConnection
    }
    AfterAll {
        $global:rubrikConnection = $previousConnection
        Remove-Variable -Name NutanixTest -Scope Global -ErrorAction SilentlyContinue
    }
    BeforeEach {
        $global:rubrikConnection = @{
            server  = 'test-server'
            header  = @{ 'Authorization' = 'Bearer test-authorization' }
            api     = 'v1'
            version = '9.0.0'
        }
        $global:NutanixTest = @{
            Uris  = New-Object System.Collections.ArrayList
            Pages = New-Object System.Collections.ArrayList
            FailAt = -1
        }
        Mock -CommandName Test-RubrikConnection -ModuleName 'Rubrik' -MockWith {}
        Mock -CommandName Get-RubrikRSCNutanixVM -ModuleName 'Rubrik' -MockWith {
            [pscustomobject]@{ id = 'rsc'; name = 'rsc-vm' }
        }
        Mock -CommandName Submit-Request -ModuleName 'Rubrik' -MockWith {
            param($uri, $header, $method, $body)
            $s = $global:NutanixTest
            [void]$s.Uris.Add($uri)
            if ($uri -match '/nutanix/vm/([^?]+)') {
                return [pscustomobject]@{ id = $Matches[1]; name = 'detail'; hasMore = $true }
            }
            $index = @($s.Uris | Where-Object { $_ -notmatch '/nutanix/vm/' }).Count - 1
            if ($index -eq $s.FailAt) { throw 'Nutanix request failed' }
            if ($index -ge 20) { throw 'Too many pagination requests' }
            if ($s.Repeat) { $repeatIndex = $s.Pages.Count - 1; $index = [Math]::Min($index, $repeatIndex) }
            if ($index -ge $s.Pages.Count) { throw 'Unexpected pagination request' }
            $page = $s.Pages[$index]
            if ($null -eq $page) { return $null }
            return ($page | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
        }
    }

    It 'retrieves every page of a large inventory in order' {
        $items = @(for ($i = 0; $i -lt 53; $i++) {
            @{ id = "vm$i"; name = "name$i"; effectiveSlaDomainName = 'Gold' }
        })
        [void]$global:NutanixTest.Pages.Add(@{ data = @($items[0..19]); hasMore = $true; total = 53 })
        [void]$global:NutanixTest.Pages.Add(@{ data = @($items[20]); hasMore = $true; total = 53 })
        [void]$global:NutanixTest.Pages.Add(@{ data = @($items[21..52]); hasMore = $false; total = 53 })

        $result = @(Get-RubrikNutanixVM)
        ($result.id -join ',') | Should BeExactly (($items | ForEach-Object { $_.id }) -join ',')
        $global:NutanixTest.Uris.Count | Should Be 3
        $global:NutanixTest.Uris[0] | Should BeExactly 'https://test-server/api/internal/nutanix/vm?is_relic=False'
        $global:NutanixTest.Uris[1] | Should BeExactly 'https://test-server/api/internal/nutanix/vm?is_relic=False&offset=20'
        $global:NutanixTest.Uris[2] | Should BeExactly 'https://test-server/api/internal/nutanix/vm?is_relic=False&offset=21'
    }

    It 'preserves filters and a custom server on subsequent pages' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='other'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='2';name='wanted'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='3';name='wanted'}); hasMore=$false })
        $result = @(Get-RubrikNutanixVM -Name 'wanted' -Relic -SLAID 'sla1' -PrimaryClusterID 'local' -Server 'other-server')
        ($result.id -join ',') | Should BeExactly '2,3'
        $global:NutanixTest.Uris.Count | Should Be 3
        $base = $global:NutanixTest.Uris[0]
        $base.StartsWith('https://other-server/api/internal/nutanix/vm?') | Should Be $true
        $base | Should Match 'is_relic=True'
        $base | Should Match 'name=wanted'
        $base | Should Match 'effective_sla_domain_id=sla1'
        $base | Should Match 'primary_cluster_id=local'
        $global:NutanixTest.Uris[1] | Should BeExactly ($base + '&offset=1')
        $global:NutanixTest.Uris[2] | Should BeExactly ($base + '&offset=2')
    }

    It 'retrieves detailed objects for virtual machines on every page' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='2';name='b'}); hasMore=$false })
        $result = @(Get-RubrikNutanixVM -DetailedObject)
        ($result.id -join ',') | Should BeExactly '1,2'
        ($result.name -join ',') | Should BeExactly 'detail,detail'
        $global:NutanixTest.Uris.Count | Should Be 4
    }

    It 'makes one request for a single virtual machine' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$false })
        $result = @(Get-RubrikNutanixVM)
        $result.Count | Should Be 1
        $result[0].id | Should BeExactly '1'
        $global:NutanixTest.Uris.Count | Should Be 1
    }

    It 'supports responses without pagination metadata' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}, @{id='2';name='b'}) })
        $result = @(Get-RubrikNutanixVM)
        ($result.id -join ',') | Should BeExactly '1,2'
        $global:NutanixTest.Uris.Count | Should Be 1
    }

    It 'returns no virtual machines for an empty inventory' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(); hasMore=$false; total=0 })
        $result = @(Get-RubrikNutanixVM)
        $global:NutanixTest.Uris.Count | Should Be 1
        foreach ($item in $result) { $item.id | Should BeNullOrEmpty }
    }

    It 'does not paginate direct lookups received through the pipeline' {
        $result = @(
            [pscustomobject]@{id='1'}, [pscustomobject]@{id='2'} | Get-RubrikNutanixVM
        )
        ($result.id -join ',') | Should BeExactly '1,2'
        $global:NutanixTest.Uris.Count | Should Be 2
    }

    It 'leaves Rubrik Security Cloud connections unchanged' {
        $global:rubrikConnection.RSCInstance = 'https://rsc.example.com'
        $result = @(Get-RubrikNutanixVM)
        $result[0].id | Should BeExactly 'rsc'
        $global:NutanixTest.Uris.Count | Should Be 0
    }

    It 'propagates an error from the first request' {
        $global:NutanixTest.FailAt = 0
        { Get-RubrikNutanixVM } | Should Throw 'Nutanix request failed'
        $global:NutanixTest.Uris.Count | Should Be 1
    }

    It 'does not return a partial inventory when a later request fails' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        $global:NutanixTest.FailAt = 1
        $global:NutanixTest.Output = New-Object System.Collections.ArrayList
        { Get-RubrikNutanixVM | ForEach-Object { [void]$global:NutanixTest.Output.Add($_) } } |
            Should Throw 'Nutanix request failed'
        $global:NutanixTest.Output.Count | Should Be 0
        $global:NutanixTest.Uris.Count | Should Be 2
    }

    It 'stops when the server repeats a page' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        $global:NutanixTest.Repeat = $true
        { Get-RubrikNutanixVM } | Should Throw 'Get-RubrikNutanixVM pagination made no progress.'
        $global:NutanixTest.Uris.Count | Should Be 2
    }

    It 'stops when a later page is empty while more results are reported' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add(@{ data = @(); hasMore=$true })
        { Get-RubrikNutanixVM } | Should Throw 'Get-RubrikNutanixVM pagination made no progress.'
        $global:NutanixTest.Uris.Count | Should Be 2
    }

    It 'rejects a missing later page' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add($null)
        { Get-RubrikNutanixVM } | Should Throw 'Get-RubrikNutanixVM received an invalid page.'
        $global:NutanixTest.Uris.Count | Should Be 2
    }

    It 'accepts an empty final page' {
        [void]$global:NutanixTest.Pages.Add(@{ data = @(@{id='1';name='a'}); hasMore=$true })
        [void]$global:NutanixTest.Pages.Add(@{ data = @(); hasMore=$false })
        $result = @(Get-RubrikNutanixVM)
        ($result.id -join ',') | Should BeExactly '1'
        $global:NutanixTest.Uris.Count | Should Be 2
    }
}
