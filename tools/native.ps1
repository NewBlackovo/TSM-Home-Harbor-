# Run each target in a fresh PowerShell 7 process. No game session is started.
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][ValidateSet('Client','Server')][string]$Target,
    [string]$Tsm
)
$ErrorActionPreference = 'Stop'
$assembly = if ($Target -eq 'Client') { 'Barotrauma' } else { 'DedicatedServer' }
$null = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'XNATypes.dll'))
if ($Target -eq 'Client') {
    $null = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'MonoGame.Framework.Windows.NetStandard.dll'))
}
$base = [Reflection.Assembly]::LoadFrom((Join-Path $Game "$assembly.dll"))
$dlc = [Reflection.Assembly]::LoadFrom((Join-Path $Game "DLC/Home & Harbor/Windows/net8.0/HomeAndHarbor$Target.dll"))
$pack = Join-Path $PSScriptRoot '../package'
$manifest = [Xml.Linq.XElement]::Load((Join-Path $pack 'filelist.xml'))
$items = [Xml.Linq.XElement]::Load((Join-Path $pack 'Items.xml'))
$depType = $base.GetType('Barotrauma.ContentPackage+Dependency', $true)
$condType = $base.GetType('Barotrauma.ContentPackage+FileConditional', $true)
$flags = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$condition = $condType.GetConstructors($flags)[0].Invoke((, $manifest.Element("FileGroup").Element("Conditional")))
$dependencies = foreach ($node in $manifest.Elements('Dependency')) {
    $depType.GetConstructors($flags)[0].Invoke(@($null, $node.psobject.BaseObject))
}
foreach ($mask in 0..3) {
    $present = [Array]::CreateInstance($depType, [int](($mask -band 1) + ($mask -shr 1)))
    $index = 0
    foreach ($i in 0..1) {
        if ($mask -band (1 -shl $i)) { $present.SetValue($dependencies[$i].psobject.BaseObject, $index++) }
    }
    $matchesGroup = $condType.GetMethod('Match',$flags).Invoke($condition, (, $present))
    if ($matchesGroup -ne ($mask -eq 3)) { throw "Unexpected FileGroup match for mask $mask" }
}
Write-Output "$Target dependency matrix OK"

# All registrations are in this test process, with no active campaign or save.
$contentCtor = $base.GetType('Barotrauma.ContentXElement', $true).GetConstructors($flags)[0]
$file = Join-Path $pack 'filelist.xml'
$packageCtor = $base.GetType('Barotrauma.RegularPackage', $true).GetConstructors($flags)[0]
$package = $packageCtor.Invoke(@([Xml.Linq.XDocument]::Load($file), [string]$file))
if ($package.FatalLoadErrors.Count -or $package.Dependencies.Count -ne 2 -or
    @($package.AllFiles).Count -ne 9) { throw 'Unexpected content manifest' }
$itemFiles = @($package.AllFiles | Where-Object { $_.GetType().Name -eq 'ItemFile' })
if ($itemFiles.Count -ne 2) { throw 'Expected two item files' }
$roomItems = [Xml.Linq.XElement]::Load((Join-Path $pack 'Map/RoomItems.xml'))
$itemType = $base.GetType('Barotrauma.ItemPrefab', $true)
foreach ($itemFile in $itemFiles) {
    $definitions = [Xml.Linq.XElement]::Load($itemFile.Path.Value)
    foreach ($item in $definitions.Elements()) {
        $xml = $contentCtor.Invoke(@($package, $item.psobject.BaseObject))
        $prefab = $itemType.GetConstructors($flags)[0].Invoke(@($xml, $itemFile.psobject.BaseObject))
        if ([string]$prefab.Identifier -ne $item.Attribute('identifier').Value) { throw 'Wrong item ID' }
        $itemType::Prefabs.Add($prefab, $false)
    }
}
$itemFile = $itemFiles | Where-Object { [IO.Path]::GetFileName($_.Path.Value) -eq 'Items.xml' }
$categoryCtor = $dlc.GetType('HomeAndHarbor.ItemCatalog+CatalogCategory', $true).GetConstructors($flags)[0]
$entries = 0
foreach ($group in $items.Descendants('Category')) {
    $xml = $contentCtor.Invoke(@($package, $group.psobject.BaseObject))
    $category = $categoryCtor.Invoke(@($null, $xml))
    $definitions = @($group.Elements('CatalogItem'))
    if ($category.CatalogItems.Count -ne $definitions.Count) { throw 'Missing catalog items' }
    for ($i = 0; $i -lt $definitions.Count; $i++) {
        $entry = $category.CatalogItems[$i]
        $want = $definitions[$i]
        $type = $entry.GetType()
        $gate = $type.GetField('requiredResearch', $flags).GetValue($entry)
        $materials = $type.GetField('resourceCosts', $flags).GetValue($entry)
        if ([string]$entry.ItemToPlace.Identifier -ne $want.Attribute('identifier').Value -or
            [string]$gate -ne $want.Element('RequiredResearch').Attribute('identifier').Value -or
            $type.GetField('maxPerOutpost', $flags).GetValue($entry) -ne 2 -or
            $type.GetField('cost', $flags).GetValue($entry) -ne [int]$want.Attribute('cost').Value -or
            ($materials.Amount -join ',') -ne (($want.Elements('ResourceCost') |
                ForEach-Object { $_.Attribute('amount').Value }) -join ',')) { throw 'Catalog mismatch' }
        $entries++
    }
}
if ($entries -ne 5) { throw 'Incorrect station count' }
Write-Output "$Target package, prefabs and $entries catalog entries OK"
function Read-HarborPrefab([string]$typeName, [Xml.Linq.XElement]$element) {
    $content = $contentCtor.Invoke(@($null, $element.psobject.BaseObject))
    $ctor = $dlc.GetType("HomeAndHarbor.$typeName", $true).GetConstructors($flags)[0]
    return $ctor.Invoke(@($null, $content))
}
$catalog = Read-HarborPrefab OutpostCatalogPrefab ([Xml.Linq.XElement]::Load((Join-Path $pack 'Catalog.xml'))).FirstNode
if (!$catalog.RequiresOutpostManagement -or [string]$catalog.RequiredTechnologyIdentifier -ne 'engineering' -or
    [string]$catalog.CatalogItemIdentifier -ne 'tsmhh_dispatch') { throw 'Wrong catalog gate' }
$techType = $dlc.GetType('HomeAndHarbor.TechnologyPrefab', $true)
$trees = @()
foreach ($folder in @((Join-Path $Game 'DLC/Home & Harbor/Content/Research'), $pack)) {
    $tree = Read-HarborPrefab TechnologyTreePrefab ([Xml.Linq.XElement]::Load((Join-Path $folder 'TechnologyTree.xml')))
    $trees += $tree
    foreach ($element in ([Xml.Linq.XElement]::Load((Join-Path $folder 'Technologies.xml'))).Elements()) {
        $tech = Read-HarborPrefab TechnologyPrefab $element
        if ($folder -eq $pack -and !$tree.Belongs($tech)) { throw "Technology outside its own tree: $($tech.Identifier)" }
        $techType::Prefabs.Add($tech, $false)
        if ($folder -eq $pack) {
            $tier = $tree.Tiers | Where-Object Identifier -eq $tech.Tier
            if ($tier.GetRow($tech) -ne [int]$element.Attribute('row').Value -or
                $tech.Cost -ne [int]$element.Attribute('cost').Value -or
                $tech.UnlockedByDefault -or $tech.UnlockTexts.Length -ne 1) { throw 'Invalid TSM tech' }
            $pre = $element.Element('Prerequisite')
            if ($null -ne $pre) {
                if ($tech.Prerequisites.Length -ne 1 -or [string]$tech.Prerequisites[0].Comparison -ne 'And' -or
                    ($tech.Prerequisites[0].Identifiers -join ',') -ne $pre.Attribute('identifiers').Value) {
                    throw 'Prerequisites changed'
                }
            } elseif ($tech.Prerequisites.Length -ne 0) { throw 'Unexpected prerequisite' }
        }
    }
}
foreach ($tree in $trees) {
    $members = @($techType::Prefabs | Where-Object { $tree.Belongs($_) })
    $isTSM = [string]$tree.Identifier -eq 'tsmhh_industry'
    if ($isTSM -and $members.Count -ne 4) { throw 'Incomplete TSM tech tree' }
    foreach ($member in $members) {
        if (([string]$member.Identifier).StartsWith('tsmhh_') -ne $isTSM) { throw 'Tech tree crossover' }
    }
    if ($Target -eq 'Client') {
        $layoutType = $dlc.GetType('HomeAndHarbor.TechnologyUIPrefabLayout', $true)
        $layout = $layoutType.GetConstructors($flags)[0].Invoke((, $tree))
        $tiles = @($layout.LayoutTiles.Values | ForEach-Object { $_ } | Where-Object Type -eq 'Prefab')
        if ($tiles.Count -ne $members.Count) { throw "Layout mismatch: $($tiles.Count) vs $($members.Count)" }
    }
    Write-Output "$Target $($tree.Identifier) $($members.Count) nodes OK"
}
# Exercise DLC module discovery with the real content path and localized text.
foreach ($text in $package.AllFiles | Where-Object { $_.GetType().Name -eq 'TextFile' }) {
    $text.LoadFile()
}
$moduleFile = $package.AllFiles | Where-Object { [IO.Path]::GetFileName($_.Path.Value) -eq 'Modules.xml' }
$moduleNode = ([Xml.Linq.XElement]::Load($moduleFile.Path.Value)).FirstNode
$moduleXml = $contentCtor.Invoke(@($package, $moduleNode.psobject.BaseObject))
$moduleType = $dlc.GetType('HomeAndHarbor.PurchasableOutpostModulePrefab', $true)
$room = $moduleType.GetConstructors($flags)[0].Invoke(@($moduleFile.psobject.BaseObject, $moduleXml))
$costs = $moduleType.GetField('resourceCosts', $flags).GetValue($room)
if (!$room.Sold -or !$room.OverrideName.Value -or !$room.OverrideDescription.Value -or
    [string]$room.Identifier -ne 'tsmhh_manufacturing_module' -or [string]$room.RequiredResearch -ne 'engineering' -or
    $room.MaxCountPerCategory -ne 1 -or $room.TimeStepsToBuild -ne 2 -or $room.Price -ne 2450 -or
    ($costs.Amount -join ',') -ne '2,2,3' -or [string]$room.OutpostInfo.Type -ne 'OutpostModule' -or
    $room.Bounds.Height -ne 304 -or $room.Bounds.Width -ne 1139 -or
    $room.HullBounds.Width -ne 1089 -or $room.HullBounds.Height -ne 208 -or
    (($room.Gaps.Position | ForEach-Object { [string]$_ } | Sort-Object) -join ',') -ne 'Left,Right' -or
    ($room.Workstations.Identifier -join ',') -ne 'tsmhh_room_receiving,tsmhh_room_research' -or
    ($room.SwappableItems.Identifier -join ',') -ne 'tsmhh_room_slot') { throw 'Room discovery failed' }
$bay = @($room.SwappableItems)[0].SwappableItem
if ($bay.CanBeBought -or [string]$bay.SwapIdentifier -ne 'tsmhh_room_swap') { throw 'Invalid bay' }
$mappings = [Xml.Linq.XElement]::Load((Join-Path $pack 'Map/SwappableInfos.xml'))
$checked = 0
foreach ($mapping in $mappings.Elements()) {
    $swap = Read-HarborPrefab OutpostSwappableInfoPrefab $mapping
    $key = [string]$swap.Identifier
    $insert = ($itemType::Prefabs | Where-Object { [string]$_.Identifier -eq $key }).SwappableItem
    $techId = [string]$swap.RequiredTechnology
    $cost = ($items.Descendants('CatalogItem') | Where-Object {
        $_.Attribute('identifier').Value -eq ($techId + '_bench')
    }).Attribute('cost').Value
    if ($key -ne ($techId + '_insert') -or !$insert.CanBeBought -or $insert.BasePrice -ne [int]$cost -or
        $insert.SwapIdentifier -ne $bay.SwapIdentifier -or $insert.SwapOrigin -ne $bay.SwapOrigin -or
        [string]$insert.ReplacementOnUninstall -ne 'tsmhh_room_slot') { throw "Invalid insert: $key" }
    $checked++
}
if ($checked -ne 4) { throw 'Missing room upgrades' }
Write-Output "$Target manufacturing room, 2 doors, 2 fixed stations, 1 bay and $checked upgrades OK"

# The campaign-specific completion callback needs a live session. Stop one point short.
$researchType = $dlc.GetType('HomeAndHarbor.Research',$true)
$createResearch = $researchType.GetConstructors($flags) | Where-Object { $_.GetParameters().Length -eq 2 }
$loadResearch = $researchType.GetConstructors($flags) | Where-Object { $_.GetParameters().Length -eq 1 }
foreach ($tech in $techType::Prefabs) {
    if (!([string]$tech.Identifier).StartsWith('tsmhh_')) { continue }
    $research = $createResearch.Invoke(@($tech.psobject.BaseObject, $false))
    $points = [int]$tech.Cost - 1
    if ($research.Progress -ne 0 -or $research.AddProgress($points) -ne 0) { throw 'Unexpected research progress' }
    $copy = $loadResearch.Invoke((, $research.Save()))
    if ($copy.Progress -ne $points -or $copy.IsFinished -or $copy.Prefab.Identifier -ne $tech.Identifier) {
        throw 'Research save mismatch'
    }
}
Write-Output "$Target partial research round trips OK"

$conversion = $dlc.GetType('HomeAndHarbor.ResourceGenerator+ConvertedItem', $true)
$read = $conversion.GetMethod('FromXml', [Reflection.BindingFlags]'Static,Public,NonPublic')
$hashes = [Collections.Generic.HashSet[uint32]]::new()
foreach ($node in $items.Descendants('ConvertItem')) {
    $bench = $node.Parent.Parent.Parent.Attribute('identifier').Value
    $recipe = $read.Invoke($null, @($node.psobject.BaseObject, $bench))
    if (!$hashes.Add($recipe.GetHash())) { throw 'Duplicate conversion hash' }
    $expected = $node.Element('ProducedItem').Attribute('item').Value
    $inputs = @($node.Elements('ConsumedItem'))
    if ($recipe.EnabledByDefault -or [string]$recipe.ResourceIdentifier -ne $node.Attribute('resource').Value -or
        [string]$recipe.OutputResource -ne 'workstation_goods' -or $recipe.ProducedItems.Length -ne 1 -or
        [string]$recipe.ProducedItems[0].Item -ne $expected -or $recipe.ProducedItems[0].Amount -ne 1 -or
        $recipe.ConsumedItems.Length -ne $inputs.Count) { throw "Bad conversion at $bench" }
    for ($i = 0; $i -lt $inputs.Count; $i++) {
        if ([string]$recipe.ConsumedItems[$i].Item -ne $inputs[$i].Attribute('item').Value -or
            $recipe.ConsumedItems[$i].Amount -ne [int]$inputs[$i].Attribute('amount').Value) { throw 'Bad input' }
    }
    if ($bench -ne 'tsmhh_packingbench') {
        $cap = $recipe.Requirements[0]
        if ($recipe.Requirements.Length -ne 1 -or [string]$cap.Item -ne $expected -or
            [string]$cap.Op -ne 'Equals' -or $cap.Comparison -ne 0) { throw "Missing stock limit at $bench" }
    }
}
Write-Output "$Target $($hashes.Count) unique native conversions OK"

# The same project must have the same native identity in the room and the catalog.
$roomHashes = [Collections.Generic.HashSet[uint32]]::new()
foreach ($n in $roomItems.Descendants('ConvertItem')) {
    $r = $read.Invoke($null, @($n.psobject.BaseObject, $n.Parent.Parent.Parent.Attribute('identifier').Value))
    if (!$roomHashes.Add($r.GetHash()) -or !$hashes.Contains($r.GetHash()) -or $r.EnabledByDefault -or
        [string]$r.ProducedItems[0].Item -eq 'tsm_metalcrate') { throw 'Unexpected room conversion' }
}
if ($roomHashes.Count -ne 12) { throw 'Missing room project' }
Write-Output "$Target 12 matching room conversions OK"

# This harness calls individual ledger operations. No world tick, live inventory or save file.
if (!$Tsm) { $Tsm = Join-Path $Game 'LocalMods/T.S.M MISSIONS-问君此去几时还' }
$otherfile = Join-Path $Tsm 'filelist.xml'
$ext = $packageCtor.Invoke(@([Xml.Linq.XDocument]::Load($otherfile), [string]$otherfile))
$wanted = @($items.Descendants('ProducedItem') | ForEach-Object { $_.Attribute('item').Value } | Where-Object { $_ -like 'tsm_*' })
$sources = @{}
foreach ($f in $ext.AllFiles) {
    if ($f.GetType().Name -ne 'ItemFile') { continue }
    foreach ($e in ([Xml.Linq.XElement]::Load($f.Path.Value)).Elements()) {
        $key = $e.Attribute('identifier').Value
        if ($key) { $sources[$key] = @($f, $e) }
    }
}
# Load the original parent before any TSM variant. An isolated child is not a usable prefab.
$added = @{}
function Add-TestProduct([string]$key) {
    if ($added[$key] -eq 'loading') { throw 'Cyclic variant' }
    if ($added[$key]) { return }
    if (!$sources.ContainsKey($key)) { throw 'Missing TSM reference' }
    $added[$key] = 'loading'
    $sourceFile, $el = $sources[$key]
    $parent = $el.Attribute('variantof').Value
    if ($parent) { Add-TestProduct $parent }
    $x = $contentCtor.Invoke(@($ext, $el.psobject.BaseObject))
    $p = $itemType.GetConstructors($flags)[0].Invoke(@($x, $sourceFile.psobject.BaseObject))
    $itemType::Prefabs.Add($p, $false)
    $added[$key] = 'ready'
}
foreach ($key in $wanted) { Add-TestProduct $key }
$resourceFile = Join-Path $Game 'DLC/Home & Harbor/Content/Economy/Resources.xml'
$goods = [Xml.Linq.XElement]::Load($resourceFile).Elements('ItemResource') | Where-Object { $_.Attribute('identifier').Value -eq 'workstation_goods' }
$resource = Read-HarborPrefab ResourcePrefab $goods
$ledgerType = $dlc.GetType('HomeAndHarbor.Resources.ItemResource', $true)
$rm = $dlc.GetType('HomeAndHarbor.ResourceManager', $true).GetConstructors($flags)[0].Invoke(@($null,$null,[Xml.Linq.XElement]::Parse("<Resources/>")))
$mfile = Join-Path $Game 'Content/Items/Materials/materials.xml'
foreach ($e in ([Xml.Linq.XElement]::Load($mfile)).Elements()) {
    if ($e.Attribute('identifier').Value -notin @('steel','plastic')) { continue }
    $x = $contentCtor.Invoke(@($package,$e.psobject.BaseObject))
    $p = $itemType.GetConstructors($flags)[0].Invoke(@($x,$itemFile.psobject.BaseObject))
    $itemType::Prefabs.Add($p, $false)
}
$mining = [Xml.Linq.XElement]::Load($resourceFile).Elements('ItemResource') | Where-Object { $_.Attribute('identifier').Value -eq 'goods_mining' }
# Minimal mining fixture. Apply the player outpost ratio only, without a campaign Location.
$fixture = [Xml.Linq.XElement]::Parse('<ItemResource identifier="goods_mining" itemratio="1" />')
foreach ($allow in $mining.Elements('Allow')) { $fixture.Add([Xml.Linq.XElement]::new($allow.psobject.BaseObject)) }
$oreResource = Read-HarborPrefab ResourcePrefab $fixture
$ctor = $ledgerType.GetConstructors($flags)[0]
$ore = $ctor.Invoke(@($oreResource.psobject.BaseObject, $rm, $null))
$prepNode = $items.Descendants('ConvertItem') | Where-Object {
    $_.Element('ProducedItem').Attribute('item').Value -eq 'tsmhh_supplylot'
}
$prep = $read.Invoke($null,@($prepNode.psobject.BaseObject, 'tsmhh_packingbench'))
$steel, $plastic = $prep.ConsumedItems[0].Item, $prep.ConsumedItems[1].Item
$lot = $prep.ProducedItems[0].Item
$ore.Modify($steel, [single]2)
if ($prep.TryConsumeItems($ore, 0, $false) -or $ore.CountItems($steel) -ne 2) { throw 'Partial debit' }
$ore.Modify($plastic, [single]1)
if (!$prep.TryConsumeItems($ore, 0, $false) -or $prep.TryConsumeItems($ore, 0, $false) -or
    $ore.CountItems($steel) -ne 0 -or $ore.CountItems($plastic) -ne 0) { throw 'Supply debit mismatch' }
$tested = 0
foreach ($node in $items.Descendants('ConvertItem')) {
    if ($node.Attribute('resource').Value -ne 'workstation_goods') { continue }
    $recipe = $read.Invoke($null, @($node.psobject.BaseObject, $node.Parent.Parent.Parent.Attribute('identifier').Value))
    $goods = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $null))
    $id = $recipe.ProducedItems[0].Item
    $price = [int]$recipe.ConsumedItems[0].Amount
    $goods.Modify($lot, [single]($price - 1))
    if (!$recipe.MeetsRequirement($goods) -or $recipe.TryConsumeItems($goods, 0, $false) -or
        $goods.CountItems($lot) -ne ($price - 1)) { throw 'Empty-stock or insufficient-lot error' }
    $goods.Modify($lot, [single]1)
    if (!$recipe.TryConsumeItems($goods, 0, $true) -or $goods.CountItems($lot) -ne $price -or
        !$recipe.TryConsumeItems($goods, 0, $false) -or $recipe.TryConsumeItems($goods, 0, $false) -or
        $goods.CountItems($lot) -ne 0) { throw 'Double debit or dry run mutation' }
    $goods.Modify($id, [single]$recipe.ProducedItems[0].Amount)
    if ($goods.CountItems($id) -ne 1 -or $recipe.MeetsRequirement($goods)) { throw 'Stock cap failed' }
    $saved = $goods.Save()
    $restored = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $saved))
    if ($restored.CountItems($id) -ne 1 -or $recipe.MeetsRequirement($restored)) { throw 'Reload failed' }
    $restored.Modify($id, [single]-1)
    if (!$recipe.MeetsRequirement($restored) -or $restored.CountItems($id) -ne 0) { throw 'Restock failed' }
    $tested++
}
if ($tested -ne $wanted.Count - 1) { throw 'Coverage mismatch' }
Write-Output "$Target $tested isolated stock tests OK (debit, cap, XML round trip, restock)"

# Compare operator behavior with an isolated copy of one item requirement.
$sampleNode = $items.Descendants('ConvertItem') | Where-Object { $_.Element('Requirement') } | Select-Object -First 1
foreach ($pair in @{'lte 0'='True,True,True';'lte 1'='False,True,True';'eq 0'='True,False,False'}.GetEnumerator()) {
    $sample = [Xml.Linq.XElement]::new($sampleNode.psobject.BaseObject)
    $sample.Element('Requirement').SetAttributeValue('condition', $pair.Key)
    $rule = $read.Invoke($null, @($sample.psobject.BaseObject, 'probe'))
    $ledger = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $null))
    $results = foreach ($count in 0..2) {
        if ($count) { $ledger.Modify($rule.ProducedItems[0].Item, [single]1) }
        $rule.MeetsRequirement($ledger)
    }
    if (($results -join ',') -ne $pair.Value) { throw "Review comparison operator $($pair.Key)" }
}
Write-Output "$Target item condition matrix OK"
