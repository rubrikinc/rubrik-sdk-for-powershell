#requires -Version 3
function Get-RubrikNutanixVM
{
  <#
      .SYNOPSIS
      Retrieves details on one or more Nutanix (AHV) virtual machines known to a Rubrik cluster

      .DESCRIPTION
      The Get-RubrikNutanixVM cmdlet is used to pull a detailed data set from a Rubrik cluster on any number of Nutanix (AHV) virtual machines

      .NOTES
      Written by Chris Wahl for community usage
      Twitter: @ChrisWahl
      GitHub: chriswahl

      .LINK
      https://rubrik.gitbook.io/rubrik-sdk-for-powershell/command-documentation/reference/get-rubriknutanixvm

      .EXAMPLE
      Get-RubrikNutanixVM -Name 'Server1'

      This will return details on all Nutanix (AHV) virtual machines named "Server1".

      .EXAMPLE
      Get-RubrikNutanixVM -Name 'Server1' -SLA Gold

      This will return details on all Nutanix (AHV) virtual machines named "Server1" that are protected by the Gold SLA Domain.

      .EXAMPLE
      Get-RubrikNutanixVM -Name 'Server1' -DetailedObject

      This will return all Nutanix (AHV) virtual machines named "Server1" and returns the Detailed Objects of these VMs

      .EXAMPLE
      Get-RubrikNutanixVM -Relic

      This will return all removed Nutanix (AHV) virtual machines that were formerly protected by Rubrik.
  #>

  [CmdletBinding(DefaultParameterSetName = 'Query')]
  Param(
    # Name of the Nutanix (AHV) virtual machine
    [Parameter(
      ParameterSetName='Query',
      Position = 0)]
    [ValidateNotNullOrEmpty()]
    [Alias('VM')]
    [String]$Name,
    # Filter results to include only relic (removed) virtual machines
    [Parameter(ParameterSetName='Query')]
    [Alias('is_relic')]
    [Switch]$Relic,
    # SLA Domain policy assigned to the virtual machine
    [Parameter(ParameterSetName='Query')]
    [String]$SLA,
    # Filter by SLA Domain assignment type
    [Parameter(ParameterSetName='Query')]
    [ValidateSet('Derived', 'Direct','Unassigned')]
    [String]$SLAAssignment,
    # Filter the summary information based on the primarycluster_id of the primary Rubrik cluster. Use 'local' as the primary_cluster_id of the Rubrik cluster that is hosting the current REST API session.
    [Parameter(ParameterSetName='Query')]
    [Alias('primary_cluster_id')]
    [String]$PrimaryClusterID,
    # Virtual machine id
    [Parameter(
      ParameterSetName='ID',
      Position = 0,
      Mandatory = $true,
      ValueFromPipelineByPropertyName = $true)]
    [ValidateNotNullOrEmpty()]
    [String]$id,
    # SLA id value
    [Parameter(ParameterSetName='Query')]
    [Alias('effective_sla_domain_id')]
    [String]$SLAID,
    # DetailedObject will retrieved the detailed Nutanix VM object, the default behavior of the API is to only retrieve a subset of the full Nutanix VM object unless we query directly by ID. Using this parameter does affect performance as more data will be retrieved and more API-queries will be performed.
    [Switch]$DetailedObject,
    # Rubrik server IP or FQDN
    [Parameter(ParameterSetName='Query')]
    [Parameter(ParameterSetName='ID')]
    [String]$Server = $global:RubrikConnection.server,
    # API version
    [Parameter(ParameterSetName='Query')]
    [Parameter(ParameterSetName='ID')]
    [String]$api = $global:RubrikConnection.api
  )

  Begin {

    # The Begin section is used to perform one-time loads of data necessary to carry out the function's purpose
    # If a command needs to be run with each iteration or pipeline input, place it in the Process section

    # Check to ensure that a session to the Rubrik cluster exists and load the needed header data for authentication
    Test-RubrikConnection

    # API data references the name of the function
    # For convenience, that name is saved here to $function
    $function = $MyInvocation.MyCommand.Name

    # Retrieve all of the URI, method, body, query, result, filter, and success details for the API endpoint
    Write-Verbose -Message "Gather API Data for $function"
    $resources = Get-RubrikAPIData -endpoint $function
    Write-Verbose -Message "Load API data for $($resources.Function)"
    Write-Verbose -Message "Description: $($resources.Description)"

  }

  Process {

    # If we are in RSC mode, call other cmdlet
    if ($global:RubrikConnection.RSCInstance) {
      Write-Verbose -Message "RSC connection detected, redirecting to Get-RubrikRSCNutanixVM"
      $response = Get-RubrikRSCNutanixVM @PSBoundParameters
      return $response
    }

    #region One-off
    # If SLA paramter defined, resolve SLAID
    If ($SLA) {
      $SLAID = Test-RubrikSLA -SLA $SLA -Inherit $Inherit -DoNotProtect $DoNotProtect
    }
    #endregion

    $uri = New-URIString -server $Server -endpoint ($resources.URI) -id $id
    $uri = Test-QueryParam -querykeys ($resources.Query.Keys) -parameters ((Get-Command $function).Parameters.Values) -uri $uri
    $body = New-BodyString -bodykeys ($resources.Body.Keys) -parameters ((Get-Command $function).Parameters.Values)
    $result = Submit-Request -uri $uri -header $Header -method $($resources.Method) -body $body

    # The list endpoint returns only the first page unless subsequent offsets are requested.
    if ((-not $PSBoundParameters.ContainsKey('id')) -and ("$($result.hasMore)" -eq 'True')) {
      $page = $result
      $allVMs = New-Object System.Collections.ArrayList
      $seenIDs = @{}
      $separator = '&'
      if (-not $uri.Contains('?')) { $separator = '?' }

      while ($true) {
        $newItems = 0
        foreach ($vm in @($page.data)) {
          if ($null -ne $vm) {
            [void]$allVMs.Add($vm)
            if ($null -eq $vm.id) {
              $newItems++
            } elseif (-not $seenIDs.ContainsKey([string]$vm.id)) {
              $seenIDs[[string]$vm.id] = $true
              $newItems++
            }
          }
        }
        if ("$($page.hasMore)" -ne 'True') { break }
        if ($newItems -eq 0) {
          throw 'Get-RubrikNutanixVM pagination made no progress.'
        }

        $nextUri = "$uri$separator" + "offset=$($allVMs.Count)"
        $page = Submit-Request -uri $nextUri -header $Header -method $($resources.Method) -body $body
        $hasData = $false
        if ($page -is [System.Collections.IDictionary]) {
          $hasData = $page.Contains('data')
        } elseif ($null -ne $page) {
          $hasData = $null -ne $page.PSObject.Properties['data']
        }
        if (-not $hasData) {
          throw 'Get-RubrikNutanixVM received an invalid page.'
        }
      }
      $result = @{ data = $allVMs.ToArray() }
    }

    $result = Test-ReturnFormat -api $api -result $result -location $resources.Result
    $result = Test-FilterObject -filter ($resources.Filter) -result $result

    if (($DetailedObject) -and (-not $PSBoundParameters.containskey('id'))) {
      for ($i = 0; $i -lt @($result).Count; $i++) {
        $Percentage = [int]($i/@($result).count*100)
        Write-Progress -Activity "DetailedObject queries in Progress, $($i+1) out of $(@($result).count)" -Status "$Percentage% Complete:" -PercentComplete $Percentage
        if ($result) {
          Get-RubrikNutanixVM -id $result[$i].id
        }
      }
    } else {
      $result = Set-ObjectTypeName -TypeName $resources.ObjectTName -result $result
      return $result
    }
  } # End of process
} # End of function