"""Build a self-contained local research and production guide. No assets are copied."""
import argparse
import json
import re
from pathlib import Path
from xml.etree import ElementTree as ET

if __package__:
    from .duties import roster
    from .production import plan_batch, production_index
    from .model import LOT, load
    from .facilities import read_modules
    from .depot import LOCKERS, CAPACITY, storage_groups, UPGRADES
else:
    from duties import roster
    from production import plan_batch, production_index
    from model import LOT, load
    from facilities import read_modules
    from depot import LOCKERS, CAPACITY, storage_groups, UPGRADES

ROOT = Path(__file__).resolve().parents[1]


def product_names(directory, wanted):
    """Use only registered Simplified Chinese item labels inside this installation."""
    directory = Path(directory).resolve()
    manifest = ET.parse(directory / "filelist.xml").getroot()
    if manifest.get("steamworkshopid") != "2852411866":
        raise ValueError("Expected a T.S.M MISSIONS directory containing filelist.xml")
    names = {}

    def files(kind):
        for entry in manifest:
            path = entry.get("file", "").replace("\\", "/")
            if entry.tag.lower() == kind and path.startswith("%ModDir%/"):
                source = (directory / path[9:]).resolve()
                if directory in source.parents and source.suffix.lower() == ".xml":
                    yield source

    for source in files("text"):
        if "simplifiedchinese" not in source.stem.lower():
            continue
        for node in ET.parse(source).getroot():
            prefix, _, key = node.tag.lower().partition(".")
            if prefix == "entityname" and key in wanted:
                label = re.sub(r"‖[^‖]*‖", "", node.text or "").strip()
                if label:
                    names[key] = label
    # Some items use an inline name instead of an entityname localization key.
    for source in files("item"):
        if len(names) == len(wanted):
            break
        for node in ET.parse(source).getroot():
            key = node.get("identifier", "").lower()
            if key in wanted and key not in names and node.get("name"):
                names[key] = re.sub(r"‖[^‖]*‖", "", node.get("name")).strip()
    return names


def render(root=ROOT, tsm=None):
    root = Path(root)
    package = root / "package"
    plan = production_index(root)
    lines, recipes = plan["lines"], plan["recipes"]
    jobs = roster(root, lines)
    lines = [dict(row, duty=jobs[row["key"]][1]) for row in lines]
    wanted = {k for k, recipe in recipes.items() if recipe["kind"] == "product"}
    parts = {key: spec["name"][0] for key, spec in load(root, "processes")["parts"].items()}
    parts[LOT] = "料包"
    # Make the web guide use the same rounded, shared-input plans as the build.
    plans = {key: plan_batch(plan, key, spec["amount"]) for key, spec in recipes.items()}
    texts = ET.parse(package / "Texts/SimplifiedChinese.xml")
    columns = {}
    for node in ET.parse(package / "TechnologyTree.xml").findall("Category"):
        key = node.get("identifier")
        columns[key[6:]] = texts.findtext("technologycategory." + key, key[6:])
    version = ET.parse(package / "filelist.xml").getroot().get("modversion")
    dispatch = ET.parse(package / "Texts/DispatchSimplifiedChinese.xml")
    offers = [node.text for node in dispatch.getroot() if node.tag.endswith(".offer")]
    rooms = read_modules(root)
    packing = ET.parse(package / "Items.xml").find(".//CatalogItem[@identifier='tsmhh_packingbench']")
    # These fees apply to a first purchase in the 1.29.5.0 DLC. A stored copy is reusable.
    inserts = {n.get("identifier"): int(n.find("SwappableItem").get("price")) // 10
               for n in ET.parse(package / "Map/RoomItems.xml").getroot() if n.find("SwappableItem") is not None}
    costs = {row["key"]: inserts["tsmhh_" + row["key"] + "_insert"] for row in lines}
    depot = {k: inserts["tsmhh_depot_" + k] for k in UPGRADES}
    storage = {item: LOCKERS[group][0] for group, ids in storage_groups(lines, recipes).items() for item in ids}
    site = dict(rooms=rooms, fees=costs, upgrades=depot, locker=storage, slots=CAPACITY,
                packing=dict(price=int(packing.get("cost")), materials={
                    r.get("item"): int(r.get("amount")) for r in packing.findall("ResourceCost")}))
    data = dict(site=site, version=version, lines=lines, columns=columns, offers=offers,
                recipes=recipes, parts=parts, plans=plans, products=len(wanted),
                names=product_names(tsm, wanted) if tsm else {})
    # Prevent names or identifiers from terminating the script element.
    payload = json.dumps(data, ensure_ascii=True, separators=(",", ":")).replace("<", r"\u003c")
    return PAGE.replace("__GUIDE_DATA__", payload)


def build(root=ROOT, output=None, tsm=None):
    target = Path(output) if output else Path(root) / "dist/guide.html"
    if target.suffix.lower() != ".html":
        raise ValueError("Guide output must be an .html file")
    page = render(root, tsm)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(page.encode("utf-8"))
    return target


PAGE = r"""<!doctype html>
<html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>TSM 军工手册 · Home &amp; Harbor</title>
<style>
:root{color-scheme:dark;--sea:#08161f;--card:#112b39;--edge:#294753;--ink:#e8f5f8;--muted:#a6bdc8;
--mint:#77e2c4;--gold:#f3c182;font:15px/1.55 system-ui,"Microsoft YaHei",sans-serif}
*{box-sizing:border-box}body{margin:auto;background:var(--sea);color:var(--ink);max-width:1640px;padding:28px 3vw 56px}
header,.bar,.row,.line,footer{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}
header{margin-bottom:24px}.tag{color:var(--mint);font:bold 12px/1.5 monospace;letter-spacing:.15em}
details{margin-top:12px}summary{cursor:pointer;color:var(--mint)}details p{margin:8px 0}h1,h2,h3,p{margin:0}h1{font-size:clamp(24px,3vw,35px);font-weight:650}h2{font-size:21px}
h3{font-size:15px;margin:20px 0 8px}small,.note,footer{color:var(--muted);font-size:13px}
strong{color:var(--mint)}button,input,select{font:inherit;background:var(--card);border:1px solid var(--edge);
color:inherit;border-radius:7px;padding:9px 12px;min-width:0}button,select{cursor:pointer}
button:hover,select:hover{border-color:var(--mint)}:focus-visible{outline:2px solid var(--gold);outline-offset:3px}
.bar{padding:14px 0;border-block:1px solid var(--edge);margin-bottom:14px;gap:8px}
#q{flex:1 1 240px}#q::placeholder{color:var(--muted)}#result{min-width:8em}#reset{color:var(--mint);background:transparent}
main{display:grid;grid-template-columns:minmax(0,1fr) minmax(330px,26%);gap:24px;align-items:start}
.matrix{display:grid;grid-template-columns:repeat(var(--cols),minmax(0,1fr));gap:7px}
.col{font-size:13px;align-self:end;text-align:center;color:var(--muted)}
.tier{margin:20px 0 10px;border-left:3px solid var(--gold);padding-left:9px}
.tile{text-align:left;display:flex;flex-direction:column;align-items:flex-start;padding:12px 10px;gap:4px;
overflow-wrap:anywhere;transition:background .12s}.tile b{font-size:15px;text-wrap:balance}.tile small:last-child{margin-top:auto}
.tile.path{background:#11393d;border-color:#3c9a8b}.tile.path b{color:var(--mint)}
.tile[aria-pressed=true]{border-color:var(--gold);background:#3b3329;box-shadow:inset 0 0 0 1px var(--gold)}
.tile[aria-pressed=true] b,.gold{color:var(--gold)}.legend{display:flex;gap:16px;flex-wrap:wrap;margin:8px 0 16px}
@media(min-width:1181px){
 main.focused{grid-template-columns:minmax(320px,38%) minmax(0,1fr)}
 main.focused .matrix{grid-template-columns:repeat(auto-fit,minmax(145px,1fr))}
}
#prior{display:flex;align-items:center;gap:6px;font-size:14px}#prior input{accent-color:var(--mint)}
aside{background:#0c202c;border:1px solid var(--edge);padding:20px;border-radius:12px;
position:sticky;top:12px;max-height:calc(100vh - 24px);overflow:auto;scroll-margin-top:12px}
.links{display:flex;flex-wrap:wrap;gap:5px;margin-bottom:8px}.links button{padding:5px 8px;font-size:13px}
.links .direct{border-color:var(--mint);color:var(--mint)}.row{gap:4px;margin:8px 0}
.line{padding:10px 0;border-bottom:1px solid var(--edge);gap:4px}.line span{font-size:13px;color:var(--muted)}
#goods,#layout{width:100%;font-size:14px}#store{padding:6px 0;color:var(--gold)}#itemid{display:block;overflow-wrap:anywhere;margin:6px 0;color:var(--muted)}
#steps{padding-left:20px;font-size:14px;margin:10px 0}#steps li{padding:3px 0;overflow-wrap:anywhere}
#steps li::marker{color:var(--gold)}#direct{margin-top:6px}#limit{color:var(--mint)}
.price{border-left:3px solid var(--mint);padding:8px 12px;background:#13363d;margin:10px 0}
#back{display:none}footer{padding:18px 0;margin-top:28px;border-top:1px solid var(--edge)}
[hidden]{display:none!important}
@media(min-width:1181px) and (max-width:1280px){.tile b{font-size:14px}.tile{padding-inline:8px}}
@media(max-width:1180px){main{display:flex;flex-direction:column}main>*{width:100%}aside{position:static;max-height:none}
#back{display:inline-block}.matrix{grid-template-columns:repeat(auto-fit,minmax(140px,1fr))}
.tile{grid-area:auto!important}.col{display:none}.bar{scroll-margin-top:12px}}
@media(max-width:550px){body{padding:20px 14px}.matrix{grid-template-columns:repeat(2,minmax(0,1fr))}
aside{padding:15px}#q{flex-basis:100%}#result{width:100%}input,select,#goods{font-size:16px}}
</style></head>
<body><header><div><div class="tag">T.S.M. &nbsp; / &nbsp; HOME &amp; HARBOR</div>
<h1>军工科研与生产</h1></div><div id="summary"></div></header>
<div class="bar" id="controls">
<input type="search" id="q" aria-label="搜索" placeholder="查课题、物品或输入「批量」「单件」">
<select id="tier" aria-label="科研层级"><option value="">全部层级</option><option value="basic">基础</option><option value="advanced">进阶</option></select>
<select id="catalog" aria-label="目录分类"><option value="">所有目录</option></select>
<button id="reset">清空筛选</button><small role="status" id="result"></small></div>
<main><section>
<div class="legend note"><span class="gold">■ 当前课题</span><strong>■ 前置课题</strong><span>选择工位查看开工方案，点击前置课题可回溯。</span></div>
<div id="tree"></div><p id="empty" hidden>没有匹配的课题或物品。请调整搜索词或目录。</p>
</section>
<aside id="detail" tabindex="-1"><div class="row"><span class="tag" id="badge"></span><button id="back">返回科技树</button></div>
<h2 id="name"></h2><p id="sub" class="note"></p>
<div class="line"><span>本项 / 累计科研点</span><strong id="points"></strong></div>
<h3><label for="goods">选择项目</label></h3><select id="goods"></select><code id="itemid"></code>
<p class="note" id="limit"></p><div id="direct"></div>
<h3><label for="layout">首批工序</label> <small> · 从零库存起步</small></h3>
<select id="layout">
<option value="one">制造间 · 单槽轮换</option>
<option value="pair">制造间 + 加工仓储舱 · 固定分工</option>
<option value="standalone">独立工位 · 按需建造</option>
</select>
<div id="materials" class="price"></div><p class="note" id="batches"></p><ol id="steps"></ol>
<h3>前置路线 <small> · 亮色为直接前置</small></h3><div id="chain" class="links"></div>
<p class="note" id="condition"></p>
<h3>建设预算 <small> · 按安装件首购计算</small></h3>
<label id="prior"><input id="built" type="checkbox">已有制造间，扣除首期造价和工期</label>
<div id="budget" class="line"></div><p class="note" id="extra"></p>
<p class="note" id="store"></p>
<h3>派工与补货</h3>
<p class="note">换装前先解除派工。每个在用工位派一名居民。扩建前检查外门朝向，预留 1140 × 304 空地。料包备齐后手动停机，按工序生产。库存目标容不下整批时自动暂停。独立备料台还可用 2 份料包做一个空货运箱。</p>
<details id="freight"><summary>跨站补给 · 运费与到达时间</summary>
<p class="note">游戏内按 Ctrl + Shift + H。两座自有站之间须有已探索的畅通航道。起点安排备料、携行或收纳人员。安保能护送加急货物，熟练后勤可减免长途费用。</p>
<div class="row"><label>航段 <input id="legs" type="number" min="1" max="999" value="4" style="width:5em"></label>
<select id="service" aria-label="运输方式"><option value="once">常规</option><option value="rush">加急</option><option value="bulk">大宗</option><option value="loop">常备</option></select></div>
<div class="row"><label><input type="checkbox" id="risk">危险海域</label>
<label><input type="checkbox" id="border">跨区</label><label><input type="checkbox" id="guard">驻防</label>
<label><input type="checkbox" id="trained">熟练后勤</label></div>
<p id="estimate" class="price" aria-live="polite"></p>
<p class="note">每批按终点缺口结算，起点保留 2 份料包，运零件时另留 1 件。常备持续补货，其他订单每批超过期限 5 步即停止。估算以游戏实际报价为准。</p></details>
<details><summary>换防队调拨 · 自有站点</summary><div class="note" id="orders"></div></details>
</aside></main>
<footer><span>仅供隔离新档规划。科研点按不同课题去重，另计原生电网与工程。建造按标价，换装按 DLC 1.29.5.0 首购估算，未计已有库存和折扣。</span>
<span id="labels"></span></footer>
<script>
"use strict";
const {lines,columns,names,version,offers,parts,plans,recipes,products,site}=__GUIDE_DATA__;
for (const message of offers) {
 const line=document.createElement("p");
 line.textContent=message;
 document.getElementById("orders").append(line);
}
const $=id=>document.getElementById(id);
function add(parent,tag,value,cls=""){
 const el=document.createElement(tag);el.className=cls;el.textContent=value;parent.append(el);return el;
}
const cats={security:"安保",devicesmaintenance:"设备维护",storage:"储存",medical:"医疗"};
const tiers={basic:"基础",advanced:"进阶"}, index=new Map(lines.map(x=>[x.key,x]));
const cols=[...new Set([...Object.keys(columns),...lines.map(x=>x.category)])].filter(c=>lines.some(x=>x.category===c));
const cat=x=>x.catalog||"security", count=x=>Object.keys(x.products).length;
const total=(list,key)=>list.reduce((n,x)=>n+x[key],0);
const money=n=>n.toLocaleString("zh-CN")+" 马克";
for(const c of new Set(lines.map(cat)))add($("catalog"),"option",cats[c]||c).value=c;
$("summary").textContent="v"+version+"　·　"+lines.length+" 项研究　/　"+products+" 种成品　/　"+total(lines,"points")+" 点";
$("labels").textContent=Object.keys(names).length?"中文名取自本地 TSM":"当前按原物品 ID 显示";
const label=k=>parts[k]||names[k]||k;
const group=x=>parts[Object.keys(x.products)[0]]?"中间件":"成品";
let selected=lines[0], term="";
function route(x,seen=new Set()){
 if(!seen.has(x)){seen.add(x);for(const p of x.needs)route(index.get(p),seen)}
 return seen;
}
function choose(x,jump=false){
 selected=x;
 const deps=route(x), chain=lines.filter(y=>deps.has(y)&&x!==y);
 for(const tile of $("tree").querySelectorAll("button")){
   const y=index.get(tile.dataset.key);
   tile.classList.toggle("path",deps.has(y)&&x!==y);
   tile.setAttribute("aria-pressed",String(x===y));
 }
 $("badge").textContent=tiers[x.tier]+"　/　"+(cats[cat(x)]||cat(x));
 $("name").textContent=x.bench[0];$("sub").textContent=x.tech[0]+" · "+x.duty+" · "+visibleCount(x)+" 种"+group(x);
 $("points").textContent=x.points+" / "+(x.points+total(chain,"points"));
 $("chain").replaceChildren();
 if(!chain.length)$("chain").textContent="起始课题";
 for(const y of chain){
  const b=add($("chain"),"button",y.tech[0]+" "+y.points,x.needs.includes(y.key)?"direct":"");
  b.onclick=()=>{clearFilters();draw(y);reveal()};
 }
 $("condition").textContent="工程开放目录和制造间，通用备件加工开放仓储舱。"+(x.tier==="advanced"?"还需原生进阶研究设施。":"基础席可用于本层。");
 const goods=$("goods");goods.replaceChildren();
 for(const k of Object.keys(x.products)){
  if(!modeFilters.has(term)||matchesProduct(k))add(goods,"option",label(k)).value=k;
 }
 const first=Object.keys(x.products).find(matchesProduct);if(first)goods.value=first;
 showMaterials();
 if(jump)reveal();
}
function reveal(){
 const box=$("detail");box.scrollTop=0;
 if(matchMedia("(max-width:1180px)").matches){box.focus({preventScroll:true});box.scrollIntoView()}
 else if(box.getBoundingClientRect().top<0)window.scrollBy(0,box.getBoundingClientRect().top-12);
}
function cost(id,title,price,material){
 const box=$(id);box.replaceChildren();add(box,"b",title);add(box,"strong",money(price));add(box,"span",material);
}
function showMaterials(){
 const key=$("goods").value,r=recipes[key], [lots,steps]=plans[key];
 const mode=$("layout").value, pair=mode==="pair", solo=mode==="standalone";
 const {manufacturing:room,depot}=site.rooms;
 $("prior").hidden=solo;
 const built=!solo&&$("built").checked;
 $("itemid").textContent=key;
 $("limit").textContent="每批 "+r.amount+" 件 · 库存目标 "+r.cap+" 件 · 单件折合 "+r.lots+" 包";
 $("direct").textContent="每批投入 "+Object.entries(r.inputs).map(([id,n])=>label(id)+" × "+n).join("、");
 const bulk=Math.floor(lots/4),single=lots%4;
 const plan=[bulk && bulk+" 次四份批量",single && single+" 次单份"].filter(Boolean).join(" ＋ ");
 $("batches").textContent=(solo?"备料台用 "+lots+" 次单份。":"制造间收货柜用 "+plan+"。")+(lots>16?"给料包预留两格。":"");
 $("materials").textContent=lots+" 份料包　=　"+(lots*2)+" 钢 ＋ "+lots+" 塑料";
 const stations=new Set();
 $("steps").replaceChildren();
 for(const [id,batches,rest] of steps){
  const step=recipes[id],line=index.get(step.line);
  stations.add(line);
  let slot=solo?"独立": "制造间";
  if(pair&&step.kind==="part")slot=line.key==="forming"?"仓储舱固定":line.key==="electronics"?"加工甲":"加工乙";
  const li=add($("steps"),"li",slot+" · "+line.bench[0]+" · "+line.duty+" · "+label(id)+" × "+(batches*step.amount));
  add(li,"small","　"+batches+" 批"+(rest?"，余 "+rest+" 件可留用":""));
 }
 const sites=[...stations], base=solo?site.packing:room;
 const fee=sites.reduce((sum,x)=>sum+(solo?x.cost:pair&&x.key==="forming"?0:
     pair&&x.key in site.upgrades?site.upgrades[x.key]:site.fees[x.key]),0);
 const totals=built?{}:{...base.materials};
 function include(k,n){totals[k]=(totals[k]||0)+n}
 if(pair)for(const [k,n] of Object.entries(depot.materials))include(k,n);
 if(solo){include("steel",total(sites,"steel"));include("fpgacircuit",total(sites,"fpga"))}
 const resources={steel:"钢",fpgacircuit:"电路",constructionmaterials:"建材"};
 const material=Object.entries(totals).map(([k,n])=>n+" "+(resources[k]||k)).join(" · ")||"无需另备建材";
 const title=built?(pair?"第二期及换装":"仅换装"):solo?"独立工位":pair?"两舱合计":"制造间";
 cost("budget",title,(built?0:base.price)+(pair?depot.price:0)+fee,material);
 $("extra").textContent=solo?"备料台和 "+sites.length+" 个专业工位，全部同时启用需 "+(sites.length+1)+" 人。":
  "工期 "+(built?(pair?depot.duration:0):room.duration+(pair?" + "+depot.duration:""))+" 步，首购换装 "+money(fee)+"。"+
  (pair?"基础加工台随舱交付。全线同时启用需 "+(sites.length+1)+" 人，科研另计。":
  "单槽按顺序安装 "+sites.length+" 种工位，备料与生产共需 2 人。");
 $("store").textContent=pair?"本项可放入"+site.locker[key]+"柜（"+site.slots+" 格）。实际收货位置由站点分配。"+
   (sites.length===1&&r.kind==="product"?"本项目无需加工，单舱即可完成。":""):
   solo?"不要求扩建。":"取回已存的同款安装件可免首购费。";
}
const modeFilters=new Map([
 ["批量",r=>r.kind==="product"&&r.amount>1],
 ["单件",r=>r.kind==="product"&&r.amount===1],
 ["中间件",r=>r.kind==="part"]
]);
const matchesProduct=k=>modeFilters.has(term)?modeFilters.get(term)(recipes[k]):(k+" "+label(k)).toLowerCase().includes(term);
const visibleCount=x=>modeFilters.has(term)?Object.keys(x.products).filter(matchesProduct).length:count(x);
function draw(preferred=selected){
 term=$("q").value.trim().toLowerCase();
 const hits=lines.filter(x=>(!$("tier").value||$("tier").value===x.tier)
  &&(!$("catalog").value||$("catalog").value===cat(x))
  &&(Object.keys(x.products).some(matchesProduct)||
     (!modeFilters.has(term)&&[x.key,...x.tech,...x.bench,x.duty,columns[x.category]].join(" ").toLowerCase().includes(term))));
 document.querySelector("main").classList.toggle("focused",hits.length>0&&hits.length<=8);
 const tree=$("tree");tree.replaceChildren();$("result").textContent="匹配 "+hits.length+" / "+lines.length+" 个工位";
 $("empty").hidden=!!hits.length;$("detail").hidden=!hits.length;
 for(const [tier,tierName] of Object.entries(tiers)){
  const rows=hits.filter(x=>x.tier===tier);if(!rows.length)continue;
  add(tree,"h3",tierName+"研究 · "+rows.length+" 项","tier");
  const grid=add(tree,"div","","matrix");grid.style.setProperty("--cols",cols.length);
  const compact=hits.length!==lines.length;
  if(!compact)for(const c of cols)add(grid,"div",columns[c]||c,"col");
  for(const x of rows){
   const b=add(grid,"button","","tile");b.dataset.key=x.key;
   if(!compact){b.style.gridColumn=cols.indexOf(x.category)+1;b.style.gridRow=x.row+2}
   add(b,"b",x.tech[0]);add(b,"small",x.bench[0]);add(b,"small",x.points+" 点 · "+visibleCount(x)+" "+group(x));
   if(term){const k=Object.keys(x.products).find(matchesProduct);if(k)add(b,"small",label(k),"gold")}
   b.onclick=()=>choose(x,true);
  }
 }
 if(hits.length)choose(hits.includes(preferred)?preferred:hits[0]);
}
function estimate(){
 const legs=Math.max(1,Math.min(999,Math.floor(Number($("legs").value)||1)));
 const mode=$("service").value,rush=mode==="rush",bulk=mode==="bulk",guard=$("guard").checked;
 const risk=Number($("risk").checked)+Number($("border").checked);
 const fee=1+Math.max(0,Math.floor((legs-1)/3)-Number($("trained").checked))+Math.max(0,risk-Number(guard))+Number(rush);
 const duration=Math.max(1,Math.ceil(legs/2)+Number(bulk)-Number(rush));
 $("estimate").textContent="最早 "+duration+" 步后到达，每批最多 "+(bulk?16:rush?4:8)+" 件，运费 "+fee+" 份料包。"+(rush&&!guard?"起点缺少驻防，加急需等待。":"");
}
$("freight").oninput=estimate;estimate();
function clearFilters(){for(const id of ["q","tier","catalog"])$(id).value=""}
$("q").oninput=()=>draw();$("tier").onchange=()=>draw();$("catalog").onchange=()=>draw();
$("built").onchange=showMaterials;$("layout").onchange=showMaterials;$("goods").onchange=showMaterials;$("reset").onclick=()=>{clearFilters();draw()};
$("back").onclick=()=>{$("controls").scrollIntoView();$("q").focus({preventScroll:true})};
draw();
</script></body></html>"""


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tsm", type=Path, help="Optional local T.S.M MISSIONS directory")
    parser.add_argument("--output", type=Path, help="Default: dist/guide.html")
    args = parser.parse_args()
    print(build(output=args.output, tsm=args.tsm))
