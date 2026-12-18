# Run each target in a fresh PowerShell 7 process. No round or campaign is started.
# -BaseOnly skips Home & Harbor entirely. See room_native.ps1 for the .sub checks.
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][ValidateSet('Client','Server')][string]$Target,
    [string]$Tsm,
    [switch]$BaseOnly
)
$ErrorActionPreference = 'Stop'
$Game = (Resolve-Path -LiteralPath $Game).Path
if (!$Tsm) { $Tsm = Join-Path $Game 'LocalMods/T.S.M MISSIONS-问君此去几时还' }
$Tsm = (Resolve-Path -LiteralPath $Tsm).Path
$data = Join-Path $PSScriptRoot '../data'
$lines = @(Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $data 'industry.json') | ConvertFrom-Json -AsHashtable)
$approval = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $data 'approved.json') | ConvertFrom-Json -AsHashtable
$products = $approval.products
$stations = @{}
foreach ($line in $lines) {
    $stations.Add('tsmhh_' + $line.key, $line)
    foreach ($product in $line.products.Keys) {
        if ($products[$product].line -ne $line.key) { throw "Unapproved production line for $product" }
    }
}
if (!$stations.Count -or !$products.Count) { throw 'Empty production data' }
$otherfile = Join-Path $Tsm 'filelist.xml'
$tsmXml = [Xml.Linq.XDocument]::Load($otherfile)
if ($tsmXml.Root.Attribute('steamworkshopid').Value -ne '2852411866' -or
    $tsmXml.Root.Attribute('modversion').Value -ne $approval.tsm) {
    throw "TSM package mismatch. Use the audited version $($approval.tsm) and specify -Tsm explicitly."
}
$assembly = if ($Target -eq 'Client') { 'Barotrauma' } else { 'DedicatedServer' }
$null = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'XNATypes.dll'))
if ($Target -eq 'Client') {
    $null = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'MonoGame.Framework.Windows.NetStandard.dll'))
}
$base = [Reflection.Assembly]::LoadFrom((Join-Path $Game "$assembly.dll"))
$flags = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$packageCtor = $base.GetType('Barotrauma.RegularPackage', $true).GetConstructors($flags)[0]
if (!$BaseOnly) {
    $dll = Join-Path $Game "DLC/Home & Harbor/Windows/net8.0/HomeAndHarbor$Target.dll"
    if (!(Test-Path -LiteralPath $dll -PathType Leaf)) {
        throw "Home & Harbor $Target assembly missing. Install the DLC for the full check. -BaseOnly checks the base game and TSM only."
    }
    # Research.OnFinished uses the game's plugin services. Let the installed
    # DLC initialize them through its own plugin rather than loading a bare DLL.
    $dlcFile = Join-Path $Game 'DLC/Home & Harbor/filelist.xml'
    $dlcManifest = [Xml.Linq.XDocument]::Load($dlcFile)
    if ($dlcManifest.Root.Attribute('steamappid').Value -ne '3714450') { throw 'Wrong DLC package' }
    # Signed plugin packages resolve the game's Data/PublicKey.dat relative to
    # the process directory. Keep the user's PowerShell location untouched.
    $oldDirectory = [Environment]::CurrentDirectory
    try {
        [Environment]::CurrentDirectory = $Game
        if ($dlcManifest.Root.Attribute('gameversion').Value -ne $base.GetName().Version.ToString()) {
            throw 'DLC targets another game build. Verify station delivery on a matching installation.'
        }
        $harbor = $packageCtor.Invoke(@($dlcManifest, [string]$dlcFile))
    } finally {
        [Environment]::CurrentDirectory = $oldDirectory
    }
    $plugin = $harbor.AllFiles | Where-Object { $_.GetType().Name -eq 'PluginInfoFile' }
    if ($harbor.FatalLoadErrors.Count -or @($plugin).Count -ne 1 -or
        [IO.Path]::GetFullPath([string]$plugin.MainPluginInfo.AssemblyPath) -ne $dll) {
        throw "Unexpected Home & Harbor $Target plugin"
    }
    $plugin.LoadFile()
    $plugin.FinalizeLoad()
    $loader = $base.GetType('Barotrauma.Plugins.PluginLoader', $true)
    $loaded = $loader.GetProperty('LoadedPlugins', [Reflection.BindingFlags]'Public,NonPublic,Static').GetValue($null)
    $dlc = ($loaded | Where-Object Info -eq $plugin).Assembly
    if (!$dlc -or [IO.Path]::GetFullPath($dlc.Location) -ne $dll) { throw 'DLC initialization failed' }
    Write-Output "$Target Home & Harbor $($dlc.GetName().Version) plugin initialized"
}
$pack = Join-Path $PSScriptRoot '../package'
$manifest = [Xml.Linq.XElement]::Load((Join-Path $pack 'filelist.xml'))
$items = [Xml.Linq.XElement]::Load((Join-Path $pack 'Items.xml'))
if ($base.GetName().Version.ToString() -ne $manifest.Attribute('gameversion').Value) {
    throw 'Game version differs from the package'
}
Write-Output "$Target $($base.GetName().Version), TSM $($approval.tsm), add-on $($manifest.Attribute('modversion').Value)"
$depType = $base.GetType('Barotrauma.ContentPackage+Dependency', $true)
$condType = $base.GetType('Barotrauma.ContentPackage+FileConditional', $true)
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
$package = $packageCtor.Invoke(@([Xml.Linq.XDocument]::Load($file), [string]$file))
if ($package.FatalLoadErrors.Count -or $package.Dependencies.Count -ne 2 -or
    @($package.AllFiles).Count -ne @($manifest.Element("FileGroup").Elements() | Where-Object { $_.Attribute("file") }).Count) { throw 'Unexpected content manifest' }
$itemFiles = @($package.AllFiles | Where-Object { $_.GetType().Name -eq 'ItemFile' })
if ($itemFiles.Count -ne 2) { throw 'Expected two item files' }
$roomItems = [Xml.Linq.XElement]::Load((Join-Path $pack 'Map/RoomItems.xml'))
$itemType = $base.GetType('Barotrauma.ItemPrefab', $true)
$equipment = @{}
foreach ($itemFile in $itemFiles) {
    $definitions = [Xml.Linq.XElement]::Load($itemFile.Path.Value)
    foreach ($item in $definitions.Elements()) {
        $xml = $contentCtor.Invoke(@($package, $item.psobject.BaseObject))
        $prefab = $itemType.GetConstructors($flags)[0].Invoke(@($xml, $itemFile.psobject.BaseObject))
        if ([string]$prefab.Identifier -ne $item.Attribute('identifier').Value) { throw 'Wrong item ID' }
        $itemType::Prefabs.Add($prefab, $false)
        $equipment.Add([string]$prefab.Identifier, $prefab)
    }
}
$itemFile = $itemFiles | Where-Object { [IO.Path]::GetFileName($_.Path.Value) -eq 'Items.xml' }

# These checks only need the base game's own package, text and item types.
foreach ($text in $package.AllFiles | Where-Object { $_.GetType().Name -eq 'TextFile' }) {
    $text.LoadFile()
}
$texts = $base.GetType('Barotrauma.TextManager',$true)
$languages = @($texts::AvailableLanguages | ForEach-Object { [string]$_ })
if ('English' -notin $languages -or 'Simplified Chinese' -notin $languages -or
    !$texts::Get('tsmhh_industry').Value) { throw 'Missing research tab localization' }
$slot = $equipment['tsmhh_room_slot'].SwappableItem
if ($slot.CanBeBought -or [string]$slot.SwapIdentifier -ne 'tsmhh_room_swap') { throw 'Invalid slot' }
foreach ($key in $stations.Keys) {
    $bench = $equipment[$key + '_bench']
    $insert = $equipment[$key + '_insert']
    $swap = $insert.SwappableItem
    if (!$bench.Name.Value -or !$insert.Name.Value -or !$swap.CanBeBought -or
        $swap.BasePrice -ne $stations[$key].cost -or $swap.SwapIdentifier -ne $slot.SwapIdentifier -or
        $swap.SwapOrigin -ne $slot.SwapOrigin -or [string]$swap.ReplacementOnUninstall -ne 'tsmhh_room_slot' -or
        'Player' -notin @($swap.BlockedSubmarineTypes | ForEach-Object { [string]$_ })) {
        throw "Invalid native station pair: $key"
    }
}
Write-Output "$Target $($equipment.Count) add-on prefabs, two languages and $($stations.Count) station pairs OK"

# Resolve the actual parent before registering a variant. Check the effective recipe,
# not just the presence of a Fabricate element in the original XML.
$ext = $packageCtor.Invoke(@($tsmXml, [string]$otherfile))
if ($ext.FatalLoadErrors.Count) { throw 'TSM package failed to load' }
$sources = @{}
foreach ($f in $ext.AllFiles) {
    if ($f.GetType().Name -ne 'ItemFile') { continue }
    foreach ($e in ([Xml.Linq.XElement]::Load($f.Path.Value)).Elements()) {
        $key = $e.Attribute('identifier').Value
        if ($key -and ($products.Contains($key) -or $approval.parents.Contains($key) -or $key -eq 'tsm_metalcrate')) {
            $sources.Add($key, @($f, $e))
        }
    }
}
$added = @{}
function Add-TestProduct([string]$key) {
    if ($added[$key] -eq 'loading') { throw "Cyclic TSM variant $key" }
    if ($added[$key]) { return }
    if (!$sources.ContainsKey($key)) { throw "Missing TSM reference $key" }
    $added[$key] = 'loading'
    $sourceFile, $el = $sources[$key]
    $parent = $el.Attribute('variantof').Value
    if ($parent) {
        if (!$approval.parents.Contains($parent)) { throw "Unknown TSM parent for $key" }
        Add-TestProduct $parent
    }
    $x = $contentCtor.Invoke(@($ext, $el.psobject.BaseObject))
    $p = $itemType.GetConstructors($flags)[0].Invoke(@($x, $sourceFile.psobject.BaseObject))
    $itemType::Prefabs.Add($p, $false)
    if ([string]$p.Identifier -ne $key -or ($parent -and [string]$p.ParentPrefab.Identifier -ne $parent)) {
        throw "TSM parent resolution failed for $key"
    }
    $added[$key] = $p
}
foreach ($key in @($products.Keys) + 'tsm_metalcrate') { Add-TestProduct $key }
$verified = @{}
foreach ($node in $items.Descendants('ConvertItem')) {
    if ($node.Attribute('resource').Value -ne 'workstation_goods') { continue }
    $id = $node.Element('ProducedItem').Attribute('item').Value
    if ($id -eq 'tsm_metalcrate') {
        if ($node.Parent.Parent.Parent.Attribute('identifier').Value -ne 'tsmhh_packingbench' -or
            $node.Element('ConsumedItem').Attribute('item').Value -ne 'tsmhh_supplylot' -or
            [int]$node.Element('ConsumedItem').Attribute('amount').Value -ne 2) { throw 'Wrong cargo crate input' }
        continue
    }
    $station = 'tsmhh_' + $products[$id].line
    if (!$products.Contains($id) -or $node.Parent.Parent.Parent.Attribute('identifier').Value -ne ($station + '_bench') -or
        [int]$node.Element('ConsumedItem').Attribute('amount').Value -ne $stations[$station].products[$id]) {
        throw "Unexpected product or lot cost: $id"
    }
    $product = $added[$id]
    $standard = @($product.FabricationRecipes.Values | Where-Object {
        $machines = @($_.SuitableFabricatorIdentifiers | ForEach-Object { [string]$_ })
        ('fabricator' -in $machines -or 'tsm_fabricator' -in $machines) -and
            !$_.RequiresRecipe -and !$_.HideForNonTraitors -and $_.FabricationLimitMax -lt 0
    })
    if ($product.HideInMenus -or !$standard.Count) { throw "Review TSM acquisition restrictions: $id" }
    $verified.Add($id, $station)
}
if ($verified.Count -ne $products.Count) { throw 'Incomplete TSM product coverage' }
Write-Output "$Target $($verified.Count) approved native TSM products with ordinary recipes and cargo crate reference OK"
if ($BaseOnly) {
    Write-Output "$Target BASE ONLY. No Home & Harbor classes, campaign or multiplayer tested."
    return
}

$categoryCtor = $dlc.GetType('HomeAndHarbor.ItemCatalog+CatalogCategory', $true).GetConstructors($flags)[0]
$entries = @{}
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
        $entries.Add([string]$entry.ItemToPlace.Identifier, [string]$gate)
    }
}
if ($entries.Count -ne ($stations.Count + 1) -or $entries['tsmhh_packingbench'] -ne 'engineering') {
    throw 'Incorrect station count or packing bench gate'
}
Write-Output "$Target package, prefabs and $($entries.Count) catalog entries OK"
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
            $key = [string]$tech.Identifier
            $line = $stations[$key]
            $required = @($line.needs | ForEach-Object { 'tsmhh_' + $_ })
            $tier = $tree.Tiers | Where-Object Identifier -eq $tech.Tier
            if (!$line -or $entries[$key + '_bench'] -ne $key -or
                [string]$tech.Tier -ne $line.tier -or $tier.GetRow($tech) -ne $line.row -or
                $element.Attribute('category').Value -ne ('tsmhh_' + $line.category) -or
                $tech.Cost -ne $line.points -or $tech.UnlockedByDefault -or
                $tech.UnlockTexts.Length -ne 1) { throw "Invalid TSM tech: $key" }
            if ($required.Count) {
                if ($tech.Prerequisites.Length -ne 1 -or [string]$tech.Prerequisites[0].Comparison -ne 'And' -or
                    ($tech.Prerequisites[0].Identifiers -join ',') -ne ($required -join ',')) {
                    throw "Prerequisites changed: $key"
                }
            } elseif ($tech.Prerequisites.Length -ne 0) { throw 'Unexpected prerequisite' }
        }
    }
}
foreach ($tree in $trees) {
    $members = @($techType::Prefabs | Where-Object { $tree.Belongs($_) })
    $isTSM = [string]$tree.Identifier -eq 'tsmhh_industry'
    if ($isTSM -and $members.Count -ne $stations.Count) { throw 'Incomplete TSM tech tree' }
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
$checked = @{}
foreach ($mapping in $mappings.Elements()) {
    $swap = Read-HarborPrefab OutpostSwappableInfoPrefab $mapping
    $key = [string]$swap.Identifier
    $insert = $equipment[$key].SwappableItem
    $techId = [string]$swap.RequiredTechnology
    if (!$stations.ContainsKey($techId) -or $key -ne ($techId + '_insert') -or
        $insert.SwapIdentifier -ne $bay.SwapIdentifier -or $insert.SwapOrigin -ne $bay.SwapOrigin) {
        throw "Invalid insert: $key"
    }
    $checked.Add($techId, $key)
}
if ($checked.Count -ne $stations.Count) { throw 'Missing room upgrades' }
Write-Output "$Target manufacturing room, 2 doors, 2 fixed stations, 1 bay and $($checked.Count) upgrades OK"

# HH-02 / HH-07. Exercise the complete manager lifecycle in memory. Selection
# here is an API call, not the UI. HasAllPrerequisites additionally needs an
# active campaign map and staffed generators for its tier check.
# 1.29 checks the current session before crediting points. Create a native
# non-campaign session. The tier and workstation gates are tested on a real
# campaign map in campaign_case.ps1, separately from this round trip.
$sessionCtor = $base.GetType('Barotrauma.GameSession',$true).GetConstructors($flags) |
    Where-Object { $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'SubmarineInfo' }
$session = $sessionCtor.Invoke((, $null))
if ($session.Campaign) { throw 'Unexpected campaign fixture' }
$managerType = $dlc.GetType('HomeAndHarbor.ResearchManager', $true)
$newManager = $managerType.GetConstructors($flags)[0]
$manager = $newManager.Invoke((, [Xml.Linq.XElement]::Parse('<ResearchManager/>')))
$technologies = @{}
foreach ($tech in $techType::Prefabs) {
    $technologies.Add([string]$tech.Identifier, $tech)
}
$sequence = @('powergrid','engineering') + @($lines | ForEach-Object { 'tsmhh_' + $_.key })
foreach ($key in $sequence) {
    $tech = $technologies[$key]
    if (!$tech -or $manager.IsFinished($tech)) { throw "Unexpected initial research: $key" }
    foreach ($pre in $tech.Prerequisites) {
        foreach ($identifier in $pre.Identifiers) {
            if (!$manager.IsFinished($identifier)) { throw "Missing $identifier before $key" }
        }
    }
    $manager.SelectActiveResearch($tech)
    if ($manager.ActiveResearch.Progress -ne 0) { throw "Nonzero starting progress: $key" }
    $points = [int]$tech.Cost - 1
    $manager.AddResearchPoints($points)
    $manager = $newManager.Invoke((, $manager.Save()))
    if ($manager.ActiveResearch.Prefab.Identifier -ne $tech.Identifier -or
        $manager.ActiveResearch.Progress -ne $points -or $manager.IsFinished($tech)) {
        throw "Partial research reload failed: $key"
    }
    $manager.AddResearchPoints(1)
    if (!$manager.IsFinished($tech) -or $manager.ActiveResearch) { throw "Final point failed: $key" }
    $manager = $newManager.Invoke((, $manager.Save()))
    if (!$manager.IsFinished($tech.Identifier) -or $manager.ActiveResearch) {
        throw "Finished research reload failed: $key"
    }
}
foreach ($key in $sequence) {
    if (!$manager.IsFinished($technologies[$key])) { throw "Lost research: $key" }
}
Write-Output "$Target $($sequence.Count) in-memory research completions OK (partial reload, final point, finished reload)"

$conversion = $dlc.GetType('HomeAndHarbor.ResourceGenerator+ConvertedItem', $true)
$read = $conversion.GetMethod('FromXml', [Reflection.BindingFlags]'Static,Public,NonPublic')
$hashes = [Collections.Generic.HashSet[uint32]]::new()
$catalogRecipes = @{}
foreach ($node in $items.Descendants('ConvertItem')) {
    $bench = $node.Parent.Parent.Parent.Attribute('identifier').Value
    $recipe = $read.Invoke($null, @($node.psobject.BaseObject, $bench))
    if (!$hashes.Add($recipe.GetHash())) { throw 'Duplicate conversion hash' }
    $expected = $node.Element('ProducedItem').Attribute('item').Value
    $catalogRecipes.Add($expected, $recipe)
    $inputs = @($node.Elements('ConsumedItem'))
    if ($recipe.EnabledByDefault -or [string]$recipe.ResourceIdentifier -ne $node.Attribute('resource').Value -or
        [string]$recipe.OutputResource -ne 'workstation_goods' -or $recipe.ProducedItems.Length -ne 1 -or
        [string]$recipe.ProducedItems[0].Item -ne $expected -or $recipe.ProducedItems[0].Amount -ne 1 -or
        $recipe.ConsumedItems.Length -ne $inputs.Count) { throw "Bad conversion at $bench" }
    for ($i = 0; $i -lt $inputs.Count; $i++) {
        if ([string]$recipe.ConsumedItems[$i].Item -ne $inputs[$i].Attribute('item').Value -or
            $recipe.ConsumedItems[$i].Amount -ne [int]$inputs[$i].Attribute('amount').Value) { throw 'Bad input' }
    }
    if ($expected -ne 'tsmhh_supplylot') {
        $cap = $recipe.Requirements[0]
        if ($recipe.Requirements.Length -ne 1 -or [string]$cap.Item -ne $expected -or
            [string]$cap.Op -ne 'Equals' -or $cap.Comparison -ne 0) { throw "Missing stock limit at $bench" }
    }
}
if ($hashes.Count -ne ($products.Count + 2)) { throw 'Incomplete native conversions' }
Write-Output "$Target $($hashes.Count) unique native conversions OK"

# The same project must have the same native identity in the room and the catalog.
$roomHashes = [Collections.Generic.HashSet[uint32]]::new()
$roomRecipes = @{}
$bulk = $null
foreach ($n in $roomItems.Descendants('ConvertItem')) {
    $r = $read.Invoke($null, @($n.psobject.BaseObject, $n.Parent.Parent.Parent.Attribute('identifier').Value))
    $id = [string]$r.ProducedItems[0].Item
    if (!$roomHashes.Add($r.GetHash()) -or $r.EnabledByDefault) { throw "Unexpected room switch: $id" }
    if ($id -eq 'tsmhh_supplylot' -and $r.ProducedItems[0].Amount -eq 4) {
        if ($hashes.Contains($r.GetHash()) -or $r.ProducedItems[0].DisplayNameTag -ne 'tsmhh.recipe.bulklot' -or
            $r.ConsumedItems.Length -ne 2 -or $r.ConsumedItems[0].Amount -ne 8 -or $r.ConsumedItems[1].Amount -ne 4) {
            throw 'Invalid bulk supply definition'
        }
        $bulk = $r
        continue
    }
    if (!$hashes.Contains($r.GetHash()) -or
        $id -eq 'tsm_metalcrate' -or $catalogRecipes[$id].GetHash() -ne $r.GetHash()) {
        throw "Unexpected room conversion: $id"
    }
    $roomRecipes.Add($id, $r)
}
if (!$bulk -or $roomHashes.Count -ne ($products.Count + 2)) { throw 'Missing room project' }
if ($Target -eq 'Client') {
    # GetItemNameWithAmount uses the DLC crafting layout in addition to our translations.
    foreach ($text in $harbor.AllFiles | Where-Object { $_.GetType().Name -eq 'TextFile' }) { $text.LoadFile() }
    $label = $dlc.GetType('HomeAndHarbor.OutpostResourcesUI',$true).GetMethod('GetItemNameWithAmount',
        [Reflection.BindingFlags]'Public,NonPublic,Static')
    $normal = $roomRecipes['tsmhh_supplylot']
    $singleLabel = $label.Invoke($null,@($normal.ProducedItems[0],[single]1,$false)).Value
    $bulkLabel = $label.Invoke($null,@($bulk.ProducedItems[0],[single]1,$false)).Value
    if (!$singleLabel -or !$bulkLabel -or $singleLabel -eq $bulkLabel -or
        !$bulkLabel.Contains($texts::Get('tsmhh.recipe.bulklot').Value)) { throw 'Ambiguous supply amounts' }
}
Write-Output "$Target $($roomRecipes.Count) shared conversions plus distinct bulk supply OK"

# This harness calls individual ledger operations. No world tick, live inventory or save file.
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
$prep = $catalogRecipes['tsmhh_supplylot']
$steel, $plastic = $prep.ConsumedItems[0].Item, $prep.ConsumedItems[1].Item
$lot = $prep.ProducedItems[0].Item
$ore.Modify($steel, [single]2)
if ($prep.TryConsumeItems($ore, 0, $false) -or $ore.CountItems($steel) -ne 2) { throw 'Partial debit' }
$ore.Modify($plastic, [single]1)
if (!$prep.TryConsumeItems($ore, 0, $false) -or $prep.TryConsumeItems($ore, 0, $false) -or
    $ore.CountItems($steel) -ne 0 -or $ore.CountItems($plastic) -ne 0) { throw 'Supply debit mismatch' }
$tested = 0
foreach ($productId in $products.Keys) {
    $recipe = $catalogRecipes[$productId]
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
    # Even with enough lots to pay twice, the other station must pause.
    $twin = $roomRecipes[$productId]
    $goods.Modify($lot, [single]$price)
    if ($twin.MeetsRequirement($goods) -or $goods.CountItems($lot) -ne $price) {
        throw "Same product not paused across stations: $productId"
    }
    $saved = $goods.Save()
    $restored = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $saved))
    if ($restored.CountItems($id) -ne 1 -or $recipe.MeetsRequirement($restored) -or
        $twin.MeetsRequirement($restored) -or $restored.CountItems($lot) -ne $price) { throw 'Reload failed' }
    $restored.Modify($id, [single]-1)
    if (!$recipe.MeetsRequirement($restored) -or $restored.CountItems($id) -ne 0) { throw 'Restock failed' }
    if (!$twin.MeetsRequirement($restored) -or !$twin.TryConsumeItems($restored, 0, $false) -or
        $restored.CountItems($lot) -ne 0 -or $goods.CountItems($lot) -ne $price) {
        throw "Room restock after reload failed: $productId"
    }
    $tested++
}
if ($tested -ne $products.Count) { throw 'Coverage mismatch' }
Write-Output "$Target $tested isolated stock tests OK (debit, cap, XML round trip, restock)"

# HH-04 / HH-09 / HH-12. Both stations can afford their own last batch,
# but not both batches. Exercise both serial orders, including a reload
# between debits. Independent ledgers stand in for sites, not live outposts.
$managerCtor = $rm.GetType().GetConstructors($flags)[0]
$secondManager = $managerCtor.Invoke(@($null,$null,[Xml.Linq.XElement]::Parse("<Resources/>")))
$contests = 0
for ($i = 0; $i -lt $lines.Count; $i++) {
    $catalogId = @($lines[$i].products.Keys)[0]
    $roomId = @($lines[($i + 1) % $lines.Count].products.Keys)[0]
    $pair = @($catalogRecipes[$catalogId], $roomRecipes[$roomId])
    foreach ($order in 0,1) {
        $winner = $pair[$order]
        $loser = $pair[1 - $order]
        $cost = [int]$winner.ConsumedItems[0].Amount
        $budget = [Math]::Max($cost, [int]$loser.ConsumedItems[0].Amount)
        $local = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $null))
        $other = $ctor.Invoke(@($resource.psobject.BaseObject, $secondManager, $null))
        $local.Modify($lot, [single]$budget)
        $other.Modify($lot, [single]$budget)
        foreach ($candidate in $pair) {
            if (!$candidate.MeetsRequirement($local) -or !$candidate.TryConsumeItems($local, 0, $true) -or
                $local.CountItems($lot) -ne $budget) { throw 'Competing project failed preview' }
        }
        if (!$winner.TryConsumeItems($local, 0, $false)) { throw 'Missing winning batch' }
        $output = $winner.ProducedItems[0].Item
        $local.Modify($output, [single]1)
        $restored = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $local.Save()))
        foreach ($ledger in $local, $restored) {
            if ($winner.MeetsRequirement($ledger) -or !$loser.MeetsRequirement($ledger) -or
                $loser.TryConsumeItems($ledger, 0, $false) -or
                $ledger.CountItems($lot) -ne ($budget - $cost) -or $ledger.CountItems($output) -ne 1 -or
                $ledger.CountItems($loser.ProducedItems[0].Item) -ne 0) {
                throw "Last batch not conserved: $catalogId / $roomId"
            }
        }
        if ($other.CountItems($lot) -ne $budget -or $other.CountItems($output) -ne 0) {
            throw 'Other isolated ledger affected'
        }
        $contests++
    }
}
Write-Output "$Target $contests serial last-batch checks OK (room/catalog, two ledgers, XML reload)"

# Compare operator behavior with an isolated copy of one item requirement.
$sampleNode = $items.Descendants('ConvertItem') | Where-Object { $_.Element('Requirement') } | Select-Object -First 1
# 1.27.0.2 reversed lte. Keep the known regression explicit. All our stock
# requirements use eq 0, which has the same behavior in both tested versions.
$operators = @{'lte 0'='True,False,False'; 'lte 1'='True,True,False'; 'eq 0'='True,False,False'}
if ($dlc.GetName().Version -eq [version]'1.27.0.2') {
    $operators['lte 0'] = 'True,True,True'
    $operators['lte 1'] = 'False,True,True'
}
foreach ($pair in $operators.GetEnumerator()) {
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
