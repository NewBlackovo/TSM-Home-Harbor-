#Requires -Version 7.2
# HH-13. Run on the station fixture only. The server runs the actual event.
# Supply a player flag and an option index instead of opening a client UI.
param([Parameter(Mandatory)]$Carrier)
$ErrorActionPreference = 'Stop'
if (!$stationLocker -or $server.ConnectedClients.Count -or $main::GameSession -ne $session) {
    throw 'Expected the isolated station fixture without connected peers'
}
$dispatchSet = (Get-TestType EventSet)::Prefabs | Where-Object Identifier -eq 'tsmhh_reserve_dispatch'
if (!$dispatchSet.IsCampaignSet -or !$dispatchSet.Additive -or !$dispatchSet.SelectAlways -or
    ($dispatchSet.LocationTypeIdentifiers -join ',') -ne 'playeroutpost') { throw 'Wrong event scope' }
$dispatchPrefab = $dispatchSet.EventPrefabs[0].EventPrefabs | Where-Object Identifier -eq 'tsmhh_reserve_order'
$material = $items | Where-Object Identifier -eq 'tsmhh_supplylot'
$spawner = (Get-TestType Entity)::Spawner
$meta = $campaign.CampaignMetadata
$remotePlayer = $characterType.GetProperty('IsRemotePlayer',$instance)
$wasRemote = $Carrier.IsRemotePlayer
$before = $campaign.Bank.Balance
$storedBefore = @($stationLocker.OwnInventory.AllItems)
$privateFunds = $Carrier.Wallet.Balance
$original = [Xml.Linq.XElement]::Parse('<fixture/>')
$meta.Save($original)
function Get-DeliveryLots {
    $Carrier.Inventory.AllItems | Where-Object { $_.Prefab.Identifier -eq $lot }
}
function Add-DeliveryLot {
    $product = $stationItemType.GetConstructors($instance)[0].Invoke(@(
        $material.psobject.BaseObject,$stationLocker.WorldPosition,$stationShip,[uint16]0,$true))
    if (!$Carrier.Inventory.TryPutItem($product,$Carrier,$product.AllowedSlots,$false,$false,$true,$false,$false)) {
        throw 'Could not load the test delivery inventory'
    }
}
function Assert-DispatchClosed($expected,$stock,$paid) {
    # Load the actual serialized state, then start a fresh event as on re-entry.
    $stateXml = [Xml.Linq.XElement]::Parse('<fixture/>')
    $meta.Save($stateXml)
    $meta.Load($stateXml.Element('Metadata'))
    if ($meta.GetFloat($key,0) -ne $expected) { throw "Dispatch state missing: $expected" }
    $repeat = $dispatchPrefab.CreateInstance(141)
    for ($step = 0; $step -lt 20 -and !$repeat.IsFinished; $step++) { $repeat.Update(1) }
    if (!$repeat.IsFinished -or $campaign.Bank.Balance -ne ($before + $paid) -or
        $Carrier.Wallet.Balance -ne $privateFunds -or @(Get-DeliveryLots).Count -ne $stock -or
        $collected.ParentInventory -ne $Carrier.Inventory -or
        @($stationLocker.OwnInventory.AllItems).Count -ne $storedBefore.Count -or
        @($storedBefore | Where-Object { $_.ParentInventory -ne $stationLocker.OwnInventory }).Count) { throw "Dispatch replay or balance mismatch: $expected" }
}

try {
    $remotePlayer.SetValue($Carrier,$true)
    if (@(Get-DeliveryLots).Count) { throw 'Carrier must start with no supply lots' }
    Add-DeliveryLot
    foreach ($mode in 'expire','decline','short','deliver') {
        $meta.Load($original.Element('Metadata'))
        $order = $dispatchPrefab.CreateInstance(140)
        $key = $order.Actions[0].Identifier
        $dialog = $order.Actions | Where-Object { $_.GetType().Name -eq 'ConversationAction' } | Select-Object -First 1
        $prompt = $order.Actions.IndexOf($dialog)
        if ($mode -eq 'expire') {
            for ($n = 0; $n -lt 30; $n++) { $order.Update(1) }
            if ($order.IsFinished -or $meta.GetFloat($key,0) -ne 0) { throw 'Insufficient cargo triggered the offer' }
            Add-DeliveryLot
        }
        if ($mode -eq 'deliver') { Add-DeliveryLot; Add-DeliveryLot }
        for ($n = 0; $n -lt 40 -and $order.CurrentActionIndex -ne $prompt; $n++) { $order.Update(1) }
        $targets = @($order.GetTargets($dialog.TargetTag))
        if ($order.CurrentActionIndex -ne $prompt -or $targets.Count -ne 1 -or
            $targets[0] -ne $Carrier -or $meta.GetFloat($key,0) -ne 1) { throw "Wrong dispatch target: $mode" }
        if ($mode -eq 'expire') {
            Assert-DispatchClosed 1 2 0
            continue
        }
        if ($mode -eq 'short') { $Carrier.Inventory.RemoveItem(@(Get-DeliveryLots)[0]) }
        $choice = if ($mode -eq 'decline') { 1 } else { 0 }
        $dialog.GetType().GetProperty('SelectedOption',$instance).SetValue($dialog,$choice)
        for ($n = 0; $n -lt 30 -and !$order.IsFinished; $n++) {
            $order.Update(1)
            $spawner.Update($false)
            if ($meta.GetFloat($key,0) -eq 4 -or $campaign.Bank.Balance -ne $before) { break }
        }
        switch ($mode) {
            'decline' { Assert-DispatchClosed 2 2 0 }
            'short'   { Assert-DispatchClosed 4 1 0 }
            'deliver' { Assert-DispatchClosed 3 1 320 }
        }
    }
    'Dispatch passed: short inventory, expiry, decline, withdrawn goods, delivery 3 -> 1, bank +320, metadata replay'
} finally {
    $remotePlayer.SetValue($Carrier,$wasRemote)
}
