import Vnpm.CLI.Trace

namespace Tests.Trace

open Vnpm.CLI Vnpm.CLI.Trace Vnpm.Config

def run : IO Unit := do
  let cfg := ({} : Layers).set .defaults { bindings := [("heading",.text "npm"),
    ("logs-max",.number 10),("loglevel",.text "verbose")] }
  for (raw,words) in [(["token","revoke","demo"],["token","revoke","demo"]),
    (["set","key","demo"],["set","key","demo"]), (["profile"],["profile"]),
    (["get","tag"],["--otp","demo"]), (["prefix"],["--//host/:_authToken","demo"]),
    (["run","foo","--","--password=demo"],["--password=demo"]),
    (["view","https://a:demo@host"],[]), ([],["--registry","https://host/?key=demo"])] do
    unless arguments raw words == hidden do throw (IO.userError "unredacted arguments")
  let clean := arguments ["get","tag"] ["get","tag","--global"]
  unless clean.title == "npm get tag" &&
      String.join ((title clean).map (terminal cfg)) ==
      "npm verbose title npm get tag\nnpm verbose argv \"get\" \"tag\" \"--global\"\n" do
    throw (IO.userError "verbose args")
  let base := "2026-12-21T01_30_01_004Z-debug"
  let now := base ++ "-0.log"
  let prior := "2026-12-20T01_30_01_004Z-debug.log"
  let later := "2026-12-20T01_30_01_008Z-debug-24.log"
  let other := ["a" ++ now, now ++ ".save", base ++ "-.log", base ++ "-a.log",
    "/tmp/" ++ now, base ++ "-2.other", base ++ "X.log", "log"]
  unless !other.any logName && retire (some now) 1 (later :: now :: prior :: other) == [prior] &&
      retire none 0 [later,prior] == [prior,later] do throw (IO.userError "rotation")
  unless !trustedForCleanup (cfg.set .project {bindings := [("globalconfig",.text "/tmp/foo")]}) &&
      trustedForCleanup cfg do throw (IO.userError "project log paths")
  for (n,limit) in [((-5 : Int),0),(0,0),(1,1),(11,11)] do
    let options := cfg.set .cli { bindings := [("logs-max",.number n)] }
    unless limit? options == some limit do throw (IO.userError "retention")
  unless limit? (cfg.set .cli {bindings := [("logs-max",.number ⟨15,1⟩)]}) == some 2 do
    throw (IO.userError "fractional retention")
  unless record 5 (event .error "" "failed\n\nwhy") ==
      "5 error failed\n5 error\n5 error why\n" do throw (IO.userError "log records")
  unless exitLog {cfg with logTarget := some (.file now)} ==
      "npm error A complete log of this run can be found in: " ++ now ++ "\n" do
    throw (IO.userError "log footer")

end Tests.Trace
