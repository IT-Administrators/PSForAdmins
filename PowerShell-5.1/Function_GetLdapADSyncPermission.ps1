function Get-LdapDCSyncPermission {
    <#
    .SYNOPSIS
        Returns principals with DCSync-related permissions on an AD domain.

    .DESCRIPTION
        Reads the security descriptor of the Active Directory domain root directly via LDAP/.NET.

        The ActiveDirectory PowerShell module is NOT required.

        Checks for:
          - DS-Replication-Get-Changes
          - DS-Replication-Get-Changes-All
          - DS-Replication-Get-Changes-In-Filtered-Set

    .PARAMETER LdapServer
        Optional domain controller to query.

        Examples:
          dc01.contoso.com
          dc01.contoso.com:389

        If omitted, normal AD/DC discovery is used.

    .PARAMETER Raw
        Effective acl permissons.

    .EXAMPLE
        Get-LdapDCSyncPermission

    .EXAMPLE
        Get-LdapDCSyncPermission -LdapServer 'dc01.contoso.com'

    .EXAMPLE
        Get-LdapDCSyncPermission | Where-Object HasDCSync

    .EXAMPLE
        Get-LdapDCSyncPermission | Where-Object Principal -like '*svc*'

    .EXAMPLE
        Get-LdapDCSyncPermission | Export-Csv .\DCSyncPermissions.csv -NoTypeInformation
    
        .NOTES
        Written and testet in PowerShell 5.1.

    .LINK
        https://github.com/IT-Administrators/PSForAdmins/tree/main/PowerShell-5.1
    #>

    [CmdletBinding()]
    param (
        [Parameter(
        HelpMessage = "The AD DC to query. If not specified the current context DC is used.")]
        [string]$LdapServer,
        
        [Parameter(
        HelpMessage = "Raw acl entries.")]
        [switch]$Raw
    )

    begin{

    }

    process{

        $DCSyncRights = @{
            '1131f6aa-9c07-11d1-f79f-00c04fc2dcd2' = 'DS-Replication-Get-Changes'
            '1131f6ad-9c07-11d1-f79f-00c04fc2dcd2' = 'DS-Replication-Get-Changes-All'
            '89e95b76-444d-4c62-991a-0facbeda640c' = 'DS-Replication-Get-Changes-In-Filtered-Set'
        }

        try {
            if ($LdapServer) {
                $LdapPrefix = "LDAP://$LdapServer/"
            }
            else {
                $LdapPrefix = 'LDAP://'
            }

            # Determine the domain DN from RootDSE
            $RootDSE = [System.DirectoryServices.DirectoryEntry]::new("${LdapPrefix}RootDSE")

            $DomainDN = [string]$RootDSE.Properties['defaultNamingContext'].Value

            if ([string]::IsNullOrWhiteSpace($DomainDN)) {
                throw 'Unable to determine defaultNamingContext from RootDSE.'
            }
            # Write verbose output if -Verbose switch is used.
            Write-Verbose -Message "Domain DN: $DomainDN"

            # Read the domain root security descriptor
            $DomainEntry = [System.DirectoryServices.DirectoryEntry]::new(
                "${LdapPrefix}$DomainDN"
            )

            $SecurityDescriptor = $DomainEntry.ObjectSecurity

            # Find DCSync ACEs
            $Aces = foreach ($Ace in $SecurityDescriptor.Access) {

                if (($Ace.ActiveDirectoryRights -band [System.DirectoryServices.ActiveDirectoryRights]::ExtendedRight) -eq 0) {
                    continue
                }

                $ObjectType = $Ace.ObjectType.ToString().ToLowerInvariant()

                if (-not $DCSyncRights.ContainsKey($ObjectType)) {
                    continue
                }

                # Resolve identity to SID where possible
                try {
                    $Sid = $Ace.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
                }
                catch {
                    $Sid = $null
                }

                [PSCustomObject]@{
                    Principal         = $Ace.IdentityReference.Value
                    SID               = $Sid
                    Right             = $DCSyncRights[$ObjectType]
                    RightGUID         = $ObjectType
                    AccessControlType = $Ace.AccessControlType.ToString()
                    IsInherited       = $Ace.IsInherited
                    InheritanceType   = $Ace.InheritanceType.ToString()
                }
            }
            # Effective ACL permissions.
            if ($Raw) {
                $Aces
                return
            }

            # Group ACEs by principal so callers can immediately see which principals have the usual DCSync rights combination.
            $Aces | Where-Object AccessControlType -eq 'Allow' | Group-Object {
                    if ($_.SID) {
                        $_.SID
                    }
                    else {
                        $_.Principal
                    }
                } |
                ForEach-Object {

                    $PrincipalAces = $_.Group
                    $Rights = @($PrincipalAces.Right)

                    $GetChanges = 'DS-Replication-Get-Changes' -in $Rights

                    $GetChangesAll = 'DS-Replication-Get-Changes-All' -in $Rights

                    $GetChangesFilteredSet = 'DS-Replication-Get-Changes-In-Filtered-Set' -in $Rights

                    [PSCustomObject]@{
                        Principal             = $PrincipalAces[0].Principal
                        SID                   = $PrincipalAces[0].SID
                        HasDCSync             = $GetChanges -and $GetChangesAll
                        GetChanges            = $GetChanges
                        GetChangesAll         = $GetChangesAll
                        GetChangesFilteredSet = $GetChangesFilteredSet
                        Rights                = $Rights
                        DomainDN              = $DomainDN
                        LdapServer            = $LdapServer
                    }
                }
        }
        catch {
            $PSCmdlet.ThrowTerminatingError($_)
        }
        finally {
            if ($null -ne $DomainEntry) {
                $DomainEntry.Dispose()
            }

            if ($null -ne $RootDSE) {
                $RootDSE.Dispose()
            }
        }

    }
    
    end{

    }

}