# HH-20/21/22. Only inside the caller's throwaway native campaign.
param([ValidateSet('Client','Server')][string]$Side)
$ErrorActionPreference='Stop'
if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$' -or $main::GameSession -ne $session) { throw 'Expected isolated live session' }
foreach ($name in "MonoMod.Utils","MonoMod.Backports","0Harmony") { $null=[Reflection.Assembly]::LoadFrom("$game/$name.dll") }
$assembly=[Reflection.Assembly]::LoadFrom("$game/Freight/$Side.dll")
$ops=$assembly.GetType('TsmHarbor.CampaignFreight',$true)
$other.SetPlayerOwned($true,$false,$false,$false)
# Claiming a location replaces the native resource manager. Always reacquire it.
$peer=$funds.GetValue($other.ResourceManager)
$dest=$peer[$keys['workstation_goods']]
$dest.Modify($lot,[single](4-$dest.CountItems($lot)))
foreach ($place in $map.Locations) { if (!$place.Discovered) { $map.Discover($place,$false) } }
foreach ($edge in $map.Connections) { $edge.Locked=$false }
$from=$map.Locations.IndexOf($location)
$to=$map.Locations.IndexOf($otherLocation)
$generatorType.GetProperty('ItemPrefabIdentifier',$instance).SetValue($packer,$ids['tsmhh_packingbench'])
$goods.Modify($lot,[single]30)
$world=$ops.GetConstructors()[0].Invoke(@($campaign))
$book=$ops::Read($campaign)
$path=$world.Path($from,$to)
"HH freight ports $from > $to, distance $($path.Item1), risk $($path.Item2)"
if (!$world.Port($from).Staffed -or !$world.Port($to) -or $path.Item1 -lt 1) { throw 'Missing freight service' }
$routes=$assembly.GetType('TsmHarbor.Routes',$true)
$q=[Activator]::CreateInstance($assembly.GetType('TsmHarbor.Request',$true))
$guest=$routes::Handle($campaign,$q,$false)
if ($guest.Manage -or $guest.Status -ne 'ready' -or ($guest.Encode()|ConvertFrom-Json).Ports.Count -lt 2) {throw 'Guest view failed'}
$q.Op=1
$q.From=$from
$q.To=$to
$q.Next=1
$q.Target=8
if ($routes::Handle($campaign,$q,$false).Status -ne 'denied') {throw 'Guest proposal'}
$preview=$routes::Handle($campaign,$q,$true)
if ($preview.Status -ne 'quote' -or !$preview.Quote -or $ops::Read($campaign).Open.Count) {throw 'Quote changed live state'}
$q.Op=2
$q.Arrival=$preview.Quote.Due
if ($routes::Handle($campaign,$q,$true).Status -ne 'stale') {throw 'Invalid price accepted'}
$q.Price=$preview.Quote.Ceiling
if ($routes::Handle($campaign,$q,$false).Status -ne 'denied' -or $ops::Read($campaign).Open.Count) {throw 'Guest confirm'}
if ($routes::Handle($campaign,$q,$true).Status -ne 'booked' -or $routes::Handle($campaign,$q,$true).Status -ne 'stale') {throw 'Duplicate booking'}
$q.Number=1
$q.Op=3
if ($routes::Handle($campaign,$q,$false).Status -ne 'denied' -or $routes::Handle($campaign,$q,$true).Status -ne 'cancelled') {throw 'Cancellation permissions'}
$q.Next=2
$q.Op=2
if ($routes::Handle($campaign,$q,$true).Status -ne 'booked') {throw 'Rebooking failed'}
$book=$ops::Read($campaign)
if ($goods.CountItems($lot) -ne 31 -or $dest.CountItems($lot) -ne 4 -or $book.Open.Count -ne 1) {throw 'Premature stock move'}
'HH board PASS, guest, serialized view, quote, stale price, confirmation replay, cancel and rebook'
$stamp=$map.GetType().GetProperty('WorldStepCount',$instance)
$stamp.SetValue($map,[int]$book.Open[0].Due)
$active.SetValue($packer,$false)
if (!$ops::Tick($campaign) -or $ops::Read($campaign).Open[0].Status -ne 'staff') { throw 'Missing worker did not pause freight' }
$active.SetValue($packer,$true)
if ($ops::Tick($campaign)) { throw 'Duplicate world step' }
$stamp.SetValue($map,[int]($map.WorldStepCount+1))
if (!$ops::Tick($campaign)) { throw 'Shipment not settled' }
$after=$ops::Read($campaign)
$receipt=$after.Recent[0]
"After step $($map.WorldStepCount) $($after.Save()) A=$($goods.CountItems($lot)) B=$($peer[$keys['workstation_goods']].CountItems($lot))"
if ($after.Open.Count -or $receipt.Delivered -ne 4 -or $receipt.Spent -lt 1 -or
    $peer[$keys['workstation_goods']].CountItems($lot) -ne 8 -or
    $goods.CountItems($lot) -ne (27-$receipt.Spent) -or $ops::Tick($campaign)) { throw 'Wrong settlement' }
"HH freight $Side PASS, shipped $($receipt.Delivered), fee $($receipt.Spent), missing staff, duplicate tick and native metadata readback"

if ($Side -eq 'Server') {
    $file=Join-Path $game 'Data/Saves/freight.xml'
    $session.Save($file,$false)
    $doc=[Xml.Linq.XDocument]::Load($file)
    $again=(Get-TestType MultiPlayerCampaign).GetMethod('LoadNew',$static).Invoke($null,@($doc.Root.Element('MultiPlayerCampaign')))
    $restored=$ops::Read($again)
    if ($restored.Save() -ne $after.Save() -or $ops::Tick($again)) { throw 'Shipment replayed on reload' }
    foreach ($pair in @(@($from,$goods),@($to,$dest))) {
        $restoredSite=$getSite.Invoke($null,@($again.Map.Locations[$pair[0]]))
        $balance=$funds.GetValue($restoredSite.ResourceManager)[$keys['workstation_goods']]
        if ($balance.CountItems($lot) -ne $pair[1].CountItems($lot)) { throw 'Inventory changed on campaign reload' }
    }
    'HH freight receipt and both balances survived native campaign reload'
}
