import Vnpm.Runtime.Http

namespace Tests.Http

open Vnpm Vnpm.Registry.Http

def run : IO Unit := do
  -- make-fetch-happen/lib/cache/index.js and npm-registry-fetch getCacheMode.
  let url := "https://repo.invalid/p"
  let calls ← IO.mkRef 0
  let resp : Response := ⟨url, 200, "OK", [], "data".toUTF8, true⟩
  let network := fun _ => do
    calls.modify (· + 1)
    pure (.ok {resp with cached := false} : Outcome)
  for preferOffline in [false, true] do
    for preferOnline in [false, true] do
      for fresh in [false, true] do
        let flags : Mode := {offline := true, preferOffline, preferOnline}
        let .error err ← dispatch flags url none fresh network | throw (IO.userError "expected miss")
        let .ok hit ← dispatch flags url (some resp) fresh network | throw (IO.userError "expected hit")
        unless hit.cached && hit.body == resp.body && err.code == "ENOTCACHED" && (← calls.get) == 0 do
          throw (IO.userError "offline dispatch called transport")
  let _ ← dispatch {} url none false network
  let _ ← dispatch {} url (some resp) true network
  let _ ← dispatch {preferOnline := true} url (some resp) true network
  let _ ← dispatch {preferOffline := true} url (some resp) false network
  unless (← calls.get) == 2 do throw (IO.userError "HTTP dispatch precedence")
  for bad in ["file:///tmp/file", "gopher://example.invalid/", "http://", "https://user:pass@host/",
      "http://host/\noutput = \"x\"", "http://host/\\x", "http://host/\x00"] do
    if (curlInput {url := bad}).isSome then throw (IO.userError "unsafe curl target")
  for bad in [("bad:key", "header"), ("key", "fake\r\nother: value"), ("", "empty")] do
    if (curlInput {url, headers := [bad]}).isSome then throw (IO.userError "unsafe header")
  let bytes := ByteArray.mk #[0, 13, 10, 13, 10, 255]
  let raw := "HTTP/1.1 200 OK\r\nX-Test: a:b\r\n\r\n".toUTF8 ++ bytes
  let some parsed := parseResponse url raw | throw (IO.userError "valid response")
  unless parsed.body == bytes && parsed.headers == [("x-test", "a:b")] &&
      (parseResponse url "missing".toUTF8).isNone &&
      (parseResponse url "HTTP/1.1 wrong\r\n\r\n".toUTF8).isNone do
    throw (IO.userError "binary response framing")
  IO.println "HTTP offline dispatch, request validation and binary response checks passed."

end Tests.Http
