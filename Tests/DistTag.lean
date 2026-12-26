import Vnpm.Registry.DistTag
import Vnpm.Commands.DistTag

namespace Tests.DistTag

open Vnpm Registry.DistTag

def run : IO Unit := do
  let data := Json.obj [("next",.str "1.2.0"),("_etag",.str "ignored"),("Latest",.str "1.0.0")]
  let .ok t := extract "p" data | throw (IO.userError "dist-tag")
  unless lines t == ["Latest: 1.0.0","next: 1.2.0"] && (add t "next" "1.2.0").isNone &&
      add t "x" "1.2.0" == some (.put "1.2.0") && !(remove t "p" "_etag").isOk do
    throw (IO.userError "dist-tag lookup")
  if (checkTag " v1.1 ").isOk || (extract "p" (.obj [("_etag",.null)])).isOk then
    throw (IO.userError "dist-tag range or empty result")
  unless component "'a/b!@%#+" == "'a%2Fb!%40%25%23%2B" do throw (IO.userError "dist-tag encoding")
  for tag in ["",".",".."] do
    if (writePath "/p" tag).isOk then throw (IO.userError "unsafe tag component")
  -- test/lib/commands/dist-tag.js: remove existing and non-existing tags.
  let removing := DistTagCommand.removeEvent "@scoped/another" "c"
  let missing := DistTagCommand.removeEvent "@scoped/another" "nonexistent" true
  let adding := DistTagCommand.addEvent "@scoped/another" "beta" "0.6.0"
  unless removing.key == "dist-tag del" && removing.level == .verbose &&
      removing.body == "c from @scoped/another" && missing.key == "dist-tag del" &&
      missing.level == .info && missing.body == "nonexistent is not a dist-tag on @scoped/another" &&
      adding.key == "dist-tag add" && adding.body == "beta to @scoped/another@0.6.0" do
    throw (IO.userError "dist-tag command diagnostics")
  for s in ["bad\nname","bad\rname","\x1b[32m","--password","?private"] do
    unless (DistTagCommand.addEvent s s s).body == "*** to ***@***" &&
        (DistTagCommand.removeEvent s s).body == "*** from ***" do
      throw (IO.userError "dist-tag private field")
  let base := "http://127.0.0.1/"
  let url := base ++ "-/package/@s%2fp/dist-tags"
  let r : Registry.Http.Response := ⟨"unrelated",200,"",[],.empty,false,1⟩
  let lookup := DistTagCommand.httpEvent base "@s/p" url r 5 .skip
  let hit := DistTagCommand.httpEvent base "@s/p" url r 0 .hit
  unless lookup.key == "fetch" && lookup.body == "GET 200 " ++ url ++ " 5ms (cache skip)" &&
      hit.key == "cache" && hit.body == url ++ " 0ms (cache hit)" do
    throw (IO.userError "dist-tag request URL or cache state")
  for (root,name,target) in [(base,"secret",url),(base,"p",url ++ "?x"),(base,"p",url ++ "#x"),
      (base ++ "token/","p",url),(base,"p","http://user@127.0.0.1/")] do
    unless (DistTagCommand.httpEvent root name target r 1 .skip).body == "GET 200 *** 1ms (cache skip)" do
      throw (IO.userError "dist-tag private URL")
  IO.println "Distribution tags, UTF-16 listing, tag checks and URL encoding passed."

end Tests.DistTag
