import Vnpm.Registry.View
import Vnpm.Data.Display
import Vnpm.CLI.Branch

namespace Vnpm.CLI.View

open Registry Package.Update

def tagBefore (times : Json) (a b : String × Json) : Bool :=
  let date := fun ver => (ReleaseTime.millis (times.text (Inspect.asString ver))).getD 946684800000
  if a.1 == "latest" then true else if b.1 == "latest" then false
  else if date a.2 == date b.2 then a.1 >= b.1 else date a.2 > date b.2

def shown (d : Json) (k : String) : String :=
  ((d.get? k).map Inspect.asString).getD "undefined"

def pretty (doc m : Json) (now : Int) (color unicode : Bool) : Except String String := do
  let cyan := paint color "36" "39"
  let blue := paint color "34" "39"
  let green := paint color "32" "39"
  let dim := paint color "2" "22"
  let deps := (entries (m.get "dependencies")).map fun (k, v) => blue k ++ ": " ++ Inspect.asString v
  let tags := doc.get "dist-tags"
  if tags == .null then throw "Cannot convert undefined or null to object"
  let times := doc.get "time"
  let sorted := (tags.fields.mergeSort (tagBefore times)).map fun (k, v) => blue k ++ ": " ++ Inspect.asString v
  let name := shown m "name" ++ "@" ++ shown m "version"
  let license := m.get "license"
  let label := (license.string?.getD (license.text "type" "Proprietary"))
  let label := if label.isEmpty then "Proprietary" else label
  let lic := if label.trimAscii.toString.toLower == "proprietary" then paint color "31" "39" label else green label
  let count := if deps.isEmpty then "none" else toString deps.length
  let first := String.intercalate " | " [paint color "4" "24" (cyan name), lic,
    "deps: " ++ cyan count, "versions: " ++ cyan (toString (doc.get "versions").items.length)]
  let mut lines := #["", first]
  if truthy (m.get "description") then lines := lines.push (shown m "description")
  let site := m.get "homepage"
  if truthy site then lines := lines.push (blue (site.text "url" (Inspect.asString site)))
  if truthy (m.get "deprecated") then
    let warn := if unicode then " ⚠️ " else "!!"
    lines := lines.push ("\n" ++ paint color "91" "39" "DEPRECATED" ++ warn ++ " - " ++ shown m "deprecated")
  let keywords := doc.get "keywords"
  if !keywords.items.isEmpty then
    lines := lines.push ("\nkeywords: " ++ String.intercalate ", " (keywords.items.map (cyan ∘ Inspect.asString)))
  else if keywords.string?.any (!·.isEmpty) then throw "packu.keywords.map is not a function"
  let bins := (entries (m.get "bin")).map Prod.fst
  if !bins.isEmpty then lines := lines.push ("\nbin: " ++ cyan (String.intercalate ", " bins))
  let dist := m.get "dist"
  if dist == .null then throw s!"Cannot read properties of {shown m "dist"} (reading 'tarball')"
  lines := lines ++ #["\ndist", ".tarball: " ++ blue (shown dist "tarball"), ".shasum: " ++ green (shown dist "shasum")]
  if truthy (dist.get "integrity") then lines := lines.push (".integrity: " ++ green (shown dist "integrity"))
  if truthy (dist.get "unpackedSize") then
    let size := (shown dist "unpackedSize").toNat?.getD 0
    lines := lines.push (".unpackedSize: " ++ blue (Display.bytes size))
  if !deps.isEmpty then
    lines := lines ++ #["\ndependencies:", String.intercalate ", " (deps.take 24)]
    if deps.length > 24 then lines := lines.push (dim s!"(...and {deps.length - 24} more.)")
  let contact := fun u => Registry.View.person (blue (shown u "name")) (dim (shown u "email")) ""
  let maintainers := (doc.get "maintainers").items
  if !maintainers.isEmpty then
    lines := lines.push "\nmaintainers:"
    for u in maintainers do lines := lines.push ("- " ++ contact u)
  lines := lines ++ #["\ndist-tags:", String.intercalate "\n" (sorted.take 5)]
  if sorted.length > 5 then lines := lines.push (dim s!"(...and {sorted.length - 5} more.)")
  let publisher := m.get "_npmUser"
  if truthy publisher || truthy times then
    let mut info := "published"
    if let some stamp := ReleaseTime.millis (times.text (m.text "version")) then
      info := info ++ " " ++ cyan (Display.relative now stamp)
    if truthy publisher then info := info ++ " by " ++ contact publisher
    lines := lines.push ("\n" ++ info)
  return String.intercalate "\n" lines.toList

end Vnpm.CLI.View
