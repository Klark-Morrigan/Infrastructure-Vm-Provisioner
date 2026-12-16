<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by every script that checks or removes the relay.
#>

# ---------------------------------------------------------------------------
# Get-RouterSshRelayListenPort
#
#   The host-side port of the controller -> router SSH relay.
#
#   It has to equal the port Set-RouterSshRelay lays the relay on,
#   which Infrastructure.Network.Windows defaults to the same number.
#   The module exports no reader for that default, so it is held here, once,
#   for the code that filters portproxy rules by it or removes the relay.
# ---------------------------------------------------------------------------

function Get-RouterSshRelayListenPort {
    [CmdletBinding()]
    [OutputType([int])]
    param()

    2222
}
