import Vnpm.Data.NameOrder
import Vnpm.Data.StringKeys

namespace Vnpm.Runtime.PackageOrder

open Vnpm.Archive.PackageOrder

/-- Node supplies the ICU collation and Unicode case tables used by
    this installation. Assign equal values equal dense ranks. No order
    of entries or file content returned by the child is trusted. -/
private def program := "
const fs = require('node:fs')
const rows = JSON.parse(fs.readFileSync(0, 'utf8'))
const listing = process.argv[1] === 'report'
const directory = process.argv[1] === 'workspace'
const collator = new Intl.Collator('en', listing ? { numeric:true, sensitivity:'case' } : {})
const ranks = strings => {
  const ids = strings.map((_,i) => i)
  ids.sort((a,b) => collator.compare(strings[a], strings[b]))
  const result = []
  let rank = 0
  for (let i = 0; i < ids.length; i++) {
    if (i && collator.compare(strings[ids[i-1]], strings[ids[i]])) rank++
    result[ids[i]] = rank
  }
  return result
}
const whole = ranks(rows.map(row => row[row.length-1]))
const first = directory ? rows.map(() => 0) : listing
  ? rows.map(([s]) => Number(s.charAt(0) !== s.charAt(0).toUpperCase()))
  : ranks(rows.map(row => row[0].toLowerCase()))
const second = (directory || listing) ? rows.map(() => 0) : ranks(rows.map(row => row[1].toLowerCase()))
process.stdout.write(JSON.stringify(rows.map((_,i) => [first[i],second[i],whole[i]])))
"

def request {α : Type} (node : String) (mode : Mode) (items : List α) (name : α → String) :
    IO (Except String Json) := do
  if node.isEmpty || node == (← IO.appPath).toString then return .error "Node executable not found"
  let input := Json.arr (items.map fun item => .arr ((components mode (name item)).map .str))
  let kind := match mode with
    | .archive => "archive"
    | .report => "report"
    | .workspace => "workspace"
  let result ← IO.Process.binOutput {
    cmd := node, args := #["--no-global-search-paths", "-e", program, kind], inheritEnv := false
    env := #[("NODE_DISABLE_COMPILE_CACHE", some "1")]} (some input.render.toUTF8)
  if result.exitCode != 0 then return .error "English collation failed"
  let some output := String.fromUTF8? result.stdout | return .error "Invalid collation response"
  let .ok reply := Json.parse output 3 | return .error "Invalid collation ranks"
  return .ok reply

def order {α : Type} (node : String) (mode : Mode) (items : List α) (name : α → String) :
    IO (Except String (List α)) := do
  if !items.any (fun item => needed mode (name item)) then return .ok items
  let reply ← match ← request node mode items name with
    | .error msg => return .error msg
    | .ok reply => pure reply
  let some sorted := applyReply mode items reply | return .error "Invalid collation rank count or bounds"
  return .ok sorted

/-- Ask for a single set of English ranks across all dependency groups.
    The response can supply only numbers for the submitted names. -/
def tableFor (node : String) (names : List String) : IO (Except String (Option NameOrder.Table)) := do
  if NameOrder.printable names then return .ok none
  let keys := StringKeys.distinct names
  let reply ← match ← request node .workspace keys id with
    | .error msg => return .error msg
    | .ok result => pure result
  let some table := NameOrder.table? keys reply | return .error "Invalid name rank count or bounds"
  return .ok (some table)

end Vnpm.Runtime.PackageOrder
