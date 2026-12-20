import Vnpm.CLI.Suggest

namespace Tests.Suggest

open Vnpm Vnpm.CLI.Suggest

def run : IO Unit := do
  -- npm test/lib/utils/did-you-mean.js "with package.json" and "with no package.json".
  let pkg := Json.obj [("scripts", .obj [("install", .str "x"), ("posttest", .str "x")]),
    ("bin", .obj [("npx", .str "path")])]
  for data in [pkg, Json.null, Json.obj [("name", .str "missing-bin")]] do
    unless (hints "nistall" data).contains "npm install" do
      throw <| IO.userError "missing install suggestion"
  let text := hints "sttest" pkg
  unless text.contains "npm test" && text.contains "npm run posttest" &&
      (hints "npxx" pkg).contains "npm exec npx" && hints "qwuijbo" pkg == "" do
    throw <| IO.userError "missing script or executable suggestion"
  let candidates := best "build" (.obj [("scripts", .obj [
    ("buildz", .str "1"), ("builda", .str "2"), ("buildb", .str "3"), ("buildc", .str "4")])])
  unless candidates.map Candidate.key == ["buildz", "builda", "buildb"] do
    throw <| IO.userError "three results in original order"
  unless !(close (Utf16.units "abcde") ⟨"abcxy", "", ""⟩) &&
      distance (Utf16.units "a🚀") [] == 3 && distance (Utf16.units "🚀") (Utf16.units "🚁") == 1 do
    throw <| IO.userError "strict threshold or UTF-16 distance"
  IO.println "Command, package script and bin suggestion tests passed."

end Tests.Suggest
