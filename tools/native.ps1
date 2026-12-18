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
$production = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $data 'production_index.json') | ConvertFrom-Json -AsHashtable
if ($production.schema -ne 1) { throw 'Unsupported production index' }
$lines = $production.lines
$projects = $production.recipes
$approval = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $data 'approved.json') | ConvertFrom-Json -AsHashtable
$products = $approval.products
$stations = @{}
$parts = @{}
$memberships = @{}
foreach ($line in $lines) {
    $stations.Add('tsmhh_' + $line.key, $line)
    foreach ($product in $line.products.Keys) {
        $memberships.Add($product, $line.key)
        $plan = $projects[$product]
        if (!$plan -or $plan.line -ne $line.key -or $line.products[$product] -ne $plan.lots -or
            $plan.lots -lt 1 -or $plan.amount -lt 1 -or $plan.cap -lt $plan.amount -or !$plan.inputs.Count) {
            throw "Invalid indexed conversion: $product"
        }
        if ($plan.kind -eq 'part' -and $product -like 'tsmhh_*') {
            $parts.Add($product, $plan)
        } elseif ($plan.kind -ne 'product' -or $products[$product].line -ne $line.key) {
            throw "Unapproved production line for $product"
        }
        $value = 0
        foreach ($component in $plan.inputs.Keys) {
            $qty = $plan.inputs[$component]
            if ($qty -lt 1) { throw "Invalid input amount: $component" }
            if ($component -eq 'tsmhh_supplylot') {
                $value += $qty
            } else {
                $dependency = $projects[$component]
                if ($dependency.kind -ne 'part' -or $qty -gt $dependency.cap) {
                    throw "Unreachable component: $product requires $component"
                }
                $value += $qty * $dependency.lots
            }
        }
        if ($value -ne $plan.amount * $plan.lots) { throw "Unbalanced batch: $product" }
    }
}
if (!$stations.Count -or !$products.Count -or !$parts.Count -or $memberships.Count -ne $projects.Count -or
    $memberships.Count -ne $products.Count + $parts.Count) { throw 'Incomplete production data' }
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
# HH-11 / HH-18. The depot has its own swap family and follows the same
# technology, price and player-submarine restrictions as the main bay.
$bayPlans = @{
    manufacturing = @{ slot='tsmhh_room_slot'; family='tsmhh_room_swap'; count=1
        fixed=@('tsmhh_room_receiving','tsmhh_room_research'); variants=@{} }
    depot = @{ slot='tsmhh_depot_slot'; family='tsmhh_depot_swap'; count=2
        fixed=@('tsmhh_forming_bench'); variants=@{
            tsmhh_depot_electronics='tsmhh_electronics'; tsmhh_depot_armament='tsmhh_armament' } }
}
foreach ($key in $stations.Keys) { $bayPlans.manufacturing.variants.Add($key + '_insert',$key) }
$upgrades = @{}
foreach ($plan in $bayPlans.Values) {
    $slot = $equipment[$plan.slot].SwappableItem
    if ($slot.CanBeBought -or [string]$slot.SwapIdentifier -ne $plan.family) { throw "Invalid slot: $($plan.slot)" }
    foreach ($id in $plan.variants.Keys) {
        $key = $plan.variants[$id]
        $bench = $equipment[$key + '_bench']
        $insert = $equipment[$id]
        $swap = $insert.SwappableItem
        if (!$bench.Name.Value -or !$insert.Name.Value -or !$swap.CanBeBought -or
            $swap.BasePrice -ne $stations[$key].cost -or $swap.SwapIdentifier -ne $slot.SwapIdentifier -or
            $swap.SwapOrigin -ne $slot.SwapOrigin -or [string]$swap.ReplacementOnUninstall -ne $plan.slot -or
            'Player' -notin @($swap.BlockedSubmarineTypes | ForEach-Object { [string]$_ })) {
            throw "Invalid native station pair: $id"
        }
        $upgrades.Add($id,$key)
    }
}
Write-Output "$Target $($equipment.Count) add-on prefabs, two languages and $($upgrades.Count) inserts OK"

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
    $plan = $projects[$id]
    $station = 'tsmhh_' + $plan.line
    $costs = @{}
    foreach ($ingredient in $node.Elements('ConsumedItem')) {
        $costs.Add($ingredient.Attribute('item').Value, [int]$ingredient.Attribute('amount').Value)
    }
    if (!$plan -or $node.Parent.Parent.Parent.Attribute('identifier').Value -ne ($station + '_bench') -or
        [int]$node.Element('ProducedItem').Attribute('Amount').Value -ne $plan.amount -or
        $costs.Count -ne $plan.inputs.Count) { throw "Unexpected project: $id" }
    foreach ($component in $plan.inputs.Keys) {
        if ($costs[$component] -ne $plan.inputs[$component]) { throw "Wrong $component quantity at $id" }
    }
    $verified.Add($id, $station)
    if ($parts.ContainsKey($id)) {
        $part = $equipment[$id]
        if (!$part.Name.Value -or $part.MaxStackSize -lt 1 -or $part.MaxStackSizeCharacterInventory -lt 1) {
            throw "Invalid intermediate prefab: $id"
        }
        continue
    }
    $product = $added[$id]
    $standard = @($product.FabricationRecipes.Values | Where-Object {
        $machines = @($_.SuitableFabricatorIdentifiers | ForEach-Object { [string]$_ })
        ('fabricator' -in $machines -or 'tsm_fabricator' -in $machines) -and
            !$_.RequiresRecipe -and !$_.HideForNonTraitors -and $_.FabricationLimitMax -lt 0
    })
    if ($product.HideInMenus -or !$standard.Count) { throw "Review TSM acquisition restrictions: $id" }
}
if ($verified.Count -ne $projects.Count) { throw 'Incomplete project coverage' }
Write-Output "$Target $($products.Count) approved native TSM products, $($parts.Count) intermediate prefabs and cargo crate OK"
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
# HH-17 / HH-18. Check the DLC's loaded modules against construction data.
$facilities = Get-Content -Raw -Encoding UTF8 (Join-Path $pack '../data/facilities.json') | ConvertFrom-Json -AsHashtable
$moduleFile = $package.AllFiles | Where-Object { [IO.Path]::GetFileName($_.Path.Value) -eq 'Modules.xml' }
$moduleType = $dlc.GetType('HomeAndHarbor.PurchasableOutpostModulePrefab', $true)
$infoType = $base.GetType('Barotrauma.SubmarineInfo',$true)
$moduleFiles = @($package.AllFiles | Where-Object { $_.GetType().Name -eq 'OutpostModuleFile' })
if ($moduleFiles.Count -ne $facilities.modules.Count) { throw 'Incomplete saved module registrations' }
foreach ($file in $moduleFiles) { $file.LoadFile() }
$rooms = @{}
foreach ($moduleNode in ([Xml.Linq.XElement]::Load($moduleFile.Path.Value)).Elements()) {
    $moduleXml = $contentCtor.Invoke(@($package, $moduleNode.psobject.BaseObject))
    $room = $moduleType.GetConstructors($flags)[0].Invoke(@($moduleFile.psobject.BaseObject, $moduleXml))
    $key = ([string]$room.Category) -replace '^tsmhh_', ''
    $rooms.Add($key,$room)
    $terms = $facilities.modules[$key]
    $plan = $bayPlans[$key]
    $costs = @{}
    foreach ($cost in $moduleType.GetField('resourceCosts', $flags).GetValue($room)) {
        $tags = $cost.GetType().GetField('targetTags',$flags).GetValue($cost)
        if ($tags.Length -ne 1) { throw "Ambiguous construction materials: $key" }
        $costs.Add([string]$tags[0],$cost.Amount)
    }
    if (!$terms -or !$plan -or !$room.Sold -or !$room.OverrideName.Value -or !$room.OverrideDescription.Value -or
        [string]$room.Category -ne "tsmhh_$key" -or [string]$room.Identifier -ne "tsmhh_${key}_module" -or
        [string]$room.RequiredResearch -ne $terms.research -or $room.MaxCountPerCategory -ne $terms.limit -or
        $room.TimeStepsToBuild -ne $terms.duration -or $room.Price -ne $terms.price -or
        $costs.Count -ne $terms.materials.Count -or [string]$room.OutpostInfo.Type -ne 'OutpostModule' -or
        [IO.Path]::GetFullPath($room.OutpostInfo.FilePath) -ne [IO.Path]::GetFullPath((Join-Path $pack $terms.file)) -or
        $room.Bounds.Height -ne 304 -or $room.Bounds.Width -ne 1139 -or
        $room.HullBounds.Width -ne 1089 -or $room.HullBounds.Height -ne 208 -or
        (($room.Gaps.Position | ForEach-Object { [string]$_ } | Sort-Object) -join ',') -ne 'Left,Right' -or
        ($room.Workstations.Identifier -join ',') -ne ($plan.fixed -join ',') -or
        @($room.SwappableItems).Count -ne $plan.count) { throw "Room discovery failed: $key" }
    # Placed modules use the base game registry when revisiting the station.
    $saved = @($infoType::SavedSubmarines | Where-Object { $_.Name -eq $room.OutpostInfo.Name })
    if ($saved.Count -ne 1 -or !$saved[0].IsOutpostModule -or $saved[0].IsFileCorrupted -or
        [IO.Path]::GetFullPath($saved[0].FilePath) -ne [IO.Path]::GetFullPath($room.OutpostInfo.FilePath)) {
        throw "Missing saved module: $key"
    }
    foreach ($material in $terms.materials.Keys) {
        if ($costs[$material] -ne $terms.materials[$material]) { throw "Construction cost mismatch: $key / $material" }
    }
    foreach ($bay in $room.SwappableItems) {
        if ([string]$bay.Identifier -ne $plan.slot -or $bay.SwappableItem.CanBeBought -or
            [string]$bay.SwappableItem.SwapIdentifier -ne $plan.family) { throw "Invalid bay: $key" }
    }
    Write-Output "$Target $key module: registration, costs, gates, 2 doors, $($plan.fixed.Count) fixed, bays=$($plan.count) OK"
}
if ($facilities.schema -ne 1 -or $rooms.Count -ne $facilities.modules.Count -or
    $rooms.Count -ne $bayPlans.Count) { throw 'Incomplete room coverage' }
$mappings = [Xml.Linq.XElement]::Load((Join-Path $pack 'Map/SwappableInfos.xml'))
$checked = @{}
foreach ($mapping in $mappings.Elements()) {
    $swap = Read-HarborPrefab OutpostSwappableInfoPrefab $mapping
    $key = [string]$swap.Identifier
    $techId = [string]$swap.RequiredTechnology
    if (!$stations.ContainsKey($techId) -or $upgrades[$key] -ne $techId) { throw "Invalid insert: $key" }
    $checked.Add($key,$techId)
}
if ($checked.Count -ne $upgrades.Count) { throw 'Missing room upgrades' }
Write-Output "$Target $($checked.Count) swap gates OK"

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
function Assert-ProductionLimit($recipe, [string]$id) {
    if ($id -eq 'tsmhh_supplylot') {
        if ($recipe.Requirements.Length) { throw 'Supply lots cannot test the output ledger from the mining ledger' }
        return
    }
    $plan = $projects[$id]
    $margin = if ($id -eq 'tsm_metalcrate') { 0 } else { $plan.cap - $plan.amount }
    $op = if ($margin -eq 0) { 'Equals' } else { 'LessThanEquals' }
    $cap = $recipe.Requirements[0]
    if ($recipe.Requirements.Length -ne 1 -or [string]$cap.Item -ne $id -or
        [string]$cap.Op -ne $op -or $cap.Comparison -ne $margin) { throw "Invalid stock limit: $id" }
}
$catalogRecipes = @{}
foreach ($node in $items.Descendants('ConvertItem')) {
    $bench = $node.Parent.Parent.Parent.Attribute('identifier').Value
    $recipe = $read.Invoke($null, @($node.psobject.BaseObject, $bench))
    if (!$hashes.Add($recipe.GetHash())) { throw 'Duplicate conversion hash' }
    $expected = $node.Element('ProducedItem').Attribute('item').Value
    $catalogRecipes.Add($expected, $recipe)
    $produced = [int]$node.Element('ProducedItem').Attribute('Amount').Value
    $inputs = @($node.Elements('ConsumedItem'))
    if ($recipe.EnabledByDefault -or [string]$recipe.ResourceIdentifier -ne $node.Attribute('resource').Value -or
        [string]$recipe.OutputResource -ne 'workstation_goods' -or $recipe.ProducedItems.Length -ne 1 -or
        [string]$recipe.ProducedItems[0].Item -ne $expected -or $recipe.ProducedItems[0].Amount -ne $produced -or
        $recipe.ConsumedItems.Length -ne $inputs.Count) { throw "Bad conversion at $bench" }
    for ($i = 0; $i -lt $inputs.Count; $i++) {
        if ([string]$recipe.ConsumedItems[$i].Item -ne $inputs[$i].Attribute('item').Value -or
            $recipe.ConsumedItems[$i].Amount -ne [int]$inputs[$i].Attribute('amount').Value) { throw 'Bad input' }
    }
    Assert-ProductionLimit $recipe $expected
}
if ($hashes.Count -ne ($projects.Count + 2)) { throw 'Incomplete native conversions' }
Write-Output "$Target $($hashes.Count) unique native conversions OK"

# The same project must have the same native identity in the room and the catalog.
$roomHashes = [Collections.Generic.HashSet[uint32]]::new()
$roomRecipes = @{}
$depotRecipes = @{}
$bulk = $null
foreach ($n in $roomItems.Descendants('ConvertItem')) {
    $r = $read.Invoke($null, @($n.psobject.BaseObject, $n.Parent.Parent.Parent.Attribute('identifier').Value))
    $id = [string]$r.ProducedItems[0].Item
    Assert-ProductionLimit $r $id
    $machine = $n.Parent.Parent.Parent.Attribute('identifier').Value
    if ($bayPlans.depot.variants.ContainsKey($machine)) {
        if ($r.EnabledByDefault -or $r.GetHash() -ne $catalogRecipes[$id].GetHash() -or
            $bayPlans.depot.variants[$machine] -ne $verified[$id]) { throw "Unexpected depot project: $id" }
        $depotRecipes.Add($id,$r)
        continue
    }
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
$wantedDepot = @($projects.Keys | Where-Object { $verified[$_] -in $bayPlans.depot.variants.Values })
if ($depotRecipes.Count -ne $wantedDepot.Count -or !$wantedDepot.Count) { throw 'Incomplete depot projects' }
if (!$bulk -or $roomHashes.Count -ne ($projects.Count + 2)) { throw 'Missing room project' }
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
Write-Output "$Target $($roomRecipes.Count) shared conversions, separate bulk supply and $($depotRecipes.Count) depot projects OK"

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
# HH-15. Isolate each deficient input including a missing last ingredient. A failed
# preview or debit must leave all other ingredients untouched.
function Assert-InputBalance($ledger, $recipe, [int]$factor) {
    foreach ($part in $recipe.ConsumedItems) {
        if ($ledger.CountItems($part.Item) -ne ($factor * $part.Amount)) {
            throw "Input changed: $($part.Item) at $($recipe.ProducedItems[0].Item)"
        }
    }
}
$shortages = 0
foreach ($productId in $projects.Keys) {
    $plan = $projects[$productId]
    $recipe = $catalogRecipes[$productId]
    $twin = $roomRecipes[$productId]
    $goods = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $null))
    $id = $recipe.ProducedItems[0].Item
    foreach ($part in $recipe.ConsumedItems) { $goods.Modify($part.Item, [single]$part.Amount) }
    foreach ($part in $recipe.ConsumedItems) {
        $goods.Modify($part.Item, [single]-1)
        if (!$recipe.MeetsRequirement($goods) -or $recipe.TryConsumeItems($goods, 0, $true) -or
            $recipe.TryConsumeItems($goods, 0, $false) -or $twin.TryConsumeItems($goods, 0, $false)) {
            throw "Debit accepted short $($part.Item) at $productId"
        }
        $goods.Modify($part.Item, [single]1)
        Assert-InputBalance $goods $recipe 1
        $shortages++
    }
    if (!$recipe.TryConsumeItems($goods, 0, $true)) { throw "Preview refused: $productId" }
    Assert-InputBalance $goods $recipe 1
    if (!$recipe.TryConsumeItems($goods, 0, $false) -or $recipe.TryConsumeItems($goods, 0, $false)) {
        throw "Debit refused or duplicated: $productId"
    }
    Assert-InputBalance $goods $recipe 0
    # At cap - batch, a complete batch fits. At one more, even a funded
    # order must pause. Save a full store and remove exactly one batch.
    $margin = $plan.cap - $plan.amount
    $goods.Modify($id, [single]$margin)
    foreach ($part in $recipe.ConsumedItems) { $goods.Modify($part.Item, [single]$part.Amount) }
    if (!$recipe.MeetsRequirement($goods) -or !$twin.MeetsRequirement($goods)) { throw "Premature pause: $productId" }
    $goods.Modify($id, [single]1)
    if ($recipe.MeetsRequirement($goods) -or $twin.MeetsRequirement($goods)) { throw "Cap overflow: $productId" }
    $goods.Modify($id, [single]($plan.amount - 1))
    if ($goods.CountItems($id) -ne $plan.cap -or $recipe.MeetsRequirement($goods) -or $twin.MeetsRequirement($goods)) {
        throw "Stock cap failed: $productId"
    }
    $restored = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $goods.Save()))
    Assert-InputBalance $restored $recipe 1
    if ($restored.CountItems($id) -ne $plan.cap -or $recipe.MeetsRequirement($restored) -or
        $twin.MeetsRequirement($restored)) { throw "Reload failed: $productId" }
    $restored.Modify($id, [single](-$plan.amount))
    if (!$recipe.MeetsRequirement($restored) -or $restored.CountItems($id) -ne $margin -or
        !$twin.MeetsRequirement($restored) -or !$twin.TryConsumeItems($restored, 0, $false)) {
        throw "Room restock after reload failed: $productId"
    }
    Assert-InputBalance $restored $recipe 0
    Assert-InputBalance $goods $recipe 1
    $tested++
}
if ($tested -ne $projects.Count) { throw 'Coverage mismatch' }
Write-Output "$Target $tested stock tests OK ($shortages single-input shortages, debit, cap, XML reload, restock)"

# HH-04 / HH-09 / HH-12. Both stations can afford their own last batch,
# but not both batches. Exercise both serial orders, including a reload
# between debits. Independent ledgers stand in for sites, not live outposts.
$managerCtor = $rm.GetType().GetConstructors($flags)[0]
$secondManager = $managerCtor.Invoke(@($null,$null,[Xml.Linq.XElement]::Parse("<Resources/>")))
$contests = 0
$siblingContests = 0
foreach ($line in $lines) {
    $catalogId = @($line.products.Keys)[0]
    $catalogInputs = $projects[$catalogId].inputs
    # Find another line drawing the same ingredient. If the line has an
    # exclusive input, race its own insert against the standalone machine.
    $roomId = $catalogId
    foreach ($candidateId in $projects.Keys) {
        $alternate = $projects[$candidateId]
        if ($alternate.line -eq $line.key -or $alternate.inputs.Contains($catalogId) -or
            $catalogInputs.Contains($candidateId)) { continue }
        foreach ($key in $alternate.inputs.Keys) {
            if ($catalogInputs.Contains($key)) { $roomId = $candidateId; break }
        }
        if ($roomId -ne $catalogId) { break }
    }
    if ($roomId -eq $catalogId) { $siblingContests++ }
    $pair = @($catalogRecipes[$catalogId], $roomRecipes[$roomId])
    # Component-wise maximum covers either project alone but cannot cover both.
    $budget = @{}
    foreach ($candidate in $pair) {
        foreach ($part in $candidate.ConsumedItems) {
            $budget[$part.Item] = [Math]::Max([int]$budget[$part.Item], [int]$part.Amount)
        }
    }
    foreach ($order in 0,1) {
        $winner = $pair[$order]
        $loser = $pair[1 - $order]
        $local = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $null))
        $other = $ctor.Invoke(@($resource.psobject.BaseObject, $secondManager, $null))
        foreach ($key in $budget.Keys) {
            $local.Modify($key, [single]$budget[$key])
            $other.Modify($key, [single]$budget[$key])
        }
        foreach ($candidate in $pair) {
            if (!$candidate.MeetsRequirement($local) -or !$candidate.TryConsumeItems($local, 0, $true)) {
                throw 'Competing project failed preview'
            }
            foreach ($key in $budget.Keys) {
                if ($local.CountItems($key) -ne $budget[$key]) { throw 'Preview changed budget' }
            }
        }
        if (!$winner.TryConsumeItems($local, 0, $false)) { throw 'Missing winning batch' }
        $output = $winner.ProducedItems[0].Item
        $amount = $winner.ProducedItems[0].Amount
        $local.Modify($output, [single]$amount)
        $residual = $budget.Clone()
        foreach ($part in $winner.ConsumedItems) { $residual[$part.Item] -= $part.Amount }
        $restored = $ctor.Invoke(@($resource.psobject.BaseObject, $rm, $local.Save()))
        foreach ($ledger in $local, $restored) {
            $canFitAgain = ($amount * 2) -le $projects[[string]$output].cap
            if ($winner.MeetsRequirement($ledger) -ne $canFitAgain -or
                ($catalogId -ne $roomId -and (!$loser.MeetsRequirement($ledger) -or
                    $ledger.CountItems($loser.ProducedItems[0].Item))) -or
                $loser.TryConsumeItems($ledger, 0, $false) -or $ledger.CountItems($output) -ne $amount) {
                throw "Last batch not conserved: $catalogId / $roomId"
            }
            foreach ($key in $budget.Keys) {
                if ($ledger.CountItems($key) -ne $residual[$key] -or $other.CountItems($key) -ne $budget[$key]) {
                    throw "Last batch input mismatch: $key"
                }
            }
        }
        if ($other.CountItems($output)) { throw 'Other isolated ledger affected' }
        $contests++
    }
}
Write-Output "$Target $contests serial last-batch checks OK ($siblingContests same-project pairs, two ledgers, XML reload)"

# Compare operator behavior with an isolated copy of one item requirement.
$sampleNode = $items.Descendants('ConvertItem') | Where-Object { $_.Element('Requirement') } | Select-Object -First 1
# 1.27.0.2 reversed lte. Retain this regression probe separately from the
# per-project comparisons, which require working lte for buffered output.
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
