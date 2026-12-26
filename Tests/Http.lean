import Vnpm.Runtime.Http
import Vnpm.Registry.ResponseCache

namespace Tests.Http

open Vnpm Vnpm.Registry.Http
open Vnpm.Registry.ResponseCache

open Vnpm.Runtime.HttpClient.PackageRead in
private def packageReads : IO Unit := do
  -- pacote/lib/registry.js sets pacote-req-type for these GET requests.
  let base : Request :=
    {url := "http://localhost/package", headers := [("pacote-req-type", "packument"), ("accept", "application/json")]}
  let tgz := {base with headers := [("pacote-req-type", "tarball")]}
  unless eligible base none none none "" 0 && eligible tgz none none none "" 2147483647 &&
      lines base == #["pacote-req-type: packument", "accept: application/json"] do
    throw (IO.userError "package GET selection")
  for bad in [{base with url := "https://localhost/package"}, {base with url := base.url ++ "?v=1"},
      {base with url := "http://"}, {base with url := "http://localhost/\n"},
      {base with headers := []}, {base with headers := [("pacote-req-type", "other")]}] do
    if (← read? bad none none none "" 100).isSome then throw (IO.userError "package GET scope")
  for field in [("Authorization", "x"), ("prOxy-authorization", "x"), ("cookie", "x"), ("NPM-OTP", "x"),
      ("test", "x\n"), ("bad:key", "x")] do
    if eligible {base with headers := field :: base.headers} none none none "" 100 then
      throw (IO.userError "package GET header selection")
  if eligible base (some "http://localhost") none none "" 100 ||
      eligible base none (some ("a", "b")) none "" 100 ||
      eligible base none none (some {method := .post}) "" 100 ||
      eligible base none none none "127.0.0.1" 100 ||
      eligible base none none none "" 2147483648 then
    throw (IO.userError "package GET option selection")
  let bytes := "HTTP/1.1 404 Not Found\r\nContent-length: 4\r\n\r\nlost".toUTF8
  let .ok r := decode base.url 0 bytes "" | throw (IO.userError "package GET response")
  unless r.url == base.url && r.status == 404 && r.text == "lost" do
    throw (IO.userError "package GET error body")
  for (rc, code) in [(0, "EINVALIDRESPONSE"), (6, "ENOTFOUND"), (7, "ECONNREFUSED"), (18, "EFETCH"),
      (28, "ETIMEDOUT"), (56, "ECONNRESET")] do
    let .error e := decode base.url rc (if rc == 0 then ByteArray.empty else bytes) "" |
      throw (IO.userError "package GET accepted incomplete bytes")
    unless e.code == code do throw (IO.userError "package GET error mapping")
  -- test/lib/commands/ping.js. The lookup error names the host, not
  -- the port, path, or transport diagnostic supplied by the process.
  let url := "https://registry.invalid:4873/-/ping"
  let .error failure := decode url 6 bytes "extra diagnostic" |
    throw (IO.userError "unresolved host returned a response")
  unless failure.code == "ENOTFOUND" && failure.message ==
      "request to https://registry.invalid:4873/-/ping failed, reason: getaddrinfo ENOTFOUND registry.invalid" do
    throw (IO.userError s!"lookup diagnostic: {failure.message}")

def run : IO Unit := do
  packageReads
  -- make-fetch-happen/lib/cache/index.js and npm-registry-fetch getCacheMode.
  let url := "https://repo.invalid/p"
  let calls ← IO.mkRef 0
  let resp : Response := ⟨url, 200, "OK", [], "data".toUTF8, true, 1⟩
  -- npm-registry-fetch/lib/check-response.js. A local hit carries neither
  -- a network status nor a notice, even if the server faked cache headers.
  let secret := "npm_0123456789abcdef0123456789abcdefabcd"
  let urlWithToken := url ++ "/" ++ secret
  let bad := [("x-local-cache-status", "hit"), ("x-fetch-attempts","99"), ("npm-notice", secret)]
  let received := {resp with cached := false, url := urlWithToken, headers := bad, attempts := 2}
  let logged := Registry.FetchLog.complete "GET" received 7
    (Registry.FetchLog.cacheState {url := urlWithToken} received false true)
  unless logged == [.notice "npm_***",
      .http "fetch GET 200 https://repo.invalid/p/npm_*** 7ms attempt #2 (cache miss)"] &&
      Registry.FetchLog.complete "GET" {resp with headers := bad} 0 .hit ==
        [.http "cache https://repo.invalid/p 0ms (cache hit)"] &&
      Registry.FetchLog.attempt "GET" urlWithToken 1 "503" ==
        .http "fetch GET https://repo.invalid/p/npm_*** attempt 1 failed with 503" do
    throw (IO.userError s!"HTTP cache diagnostics: {repr logged}")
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
  -- make-fetch-happen/lib/cache/entry.js: vary, max-age and revalidation.
  let req : Request := {url, headers := [("accept", "application/json"), ("authorization", "private")]}
  let res := {resp with cached := false, headers := [("cache-control", "max-age=10, stale-if-error=2"),
      ("etag", "v1"), ("vary", "authorization")]}
  unless !(storable req res) && !((metadata req res 2000).render.contains "private") do
    throw (IO.userError "sensitive vary header in cache")
  let res := {res with headers := res.headers.take 2}
  let e : Cache.Entry :=
    {key := Cache.requestKey url, integrity := "test", time := 2001,
     metadata := some (metadata req res 2000)}
  unless storable req res && compatible req e && !(compatible {req with url := "https://elsewhere.invalid/"} e) &&
      fresh e 11999 && !(fresh e 12000) && reuseOnError 503 e 13999 && !(reuseOnError 503 e 14000) &&
      !(reuseOnError 404 e 2010) && !fresh e 1999 && compact [e, e] == [e] do
    throw (IO.userError "HTTP freshness or variant selection")
  -- npm-registry-fetch/lib/auth.js: exact scope, closest parent, and path boundaries.
  let cfg := Config.Layers.set {} .user {bindings := [
    ("registry", .text "https://repo.invalid/"), ("//repo.invalid/private/:_authToken", .text "example"),
    ("//repo.invalid/:_auth", .text "Zm9vOmJhcg=="), ("otp", .text "123456")]}
  let some current := Registry.Address.parse "https://repo.invalid/private/pkg?q=x#anchor" |
    throw (IO.userError "registry address")
  let header := Registry.Credentials.headers cfg current
  unless header.lookup "authorization" == some "Bearer example" &&
      header.lookup "npm-otp" == some "123456" do throw (IO.userError "registry authentication")
  let some next := Registry.Address.resolve current "%2e%2e/not-private" | throw (IO.userError "relative URL")
  unless next.format == "https://repo.invalid/not-private" &&
      (Registry.Credentials.headers cfg next).lookup "authorization" == some "Basic Zm9vOmJhcg==" &&
      ((Registry.Credentials.forward cfg current next header).lookup "authorization").isNone do
    throw (IO.userError "escaped dot path escaped credential checks")
  for raw in ["http://repo.invalid/private/p", "https://repo.invalid:8888/private/p",
              "https://repo.invalid.other/private/p"] do
    let some dest := Registry.Address.parse raw | throw (IO.userError "cross-origin address")
    unless (Registry.Credentials.forward cfg current dest (header ++ [("Cookie", "fake")])).isEmpty do
      throw (IO.userError "sensitive headers crossed an origin")
  let redirected := {resp with status := 302, headers := [("location", "/other")]}
  unless (Registry.Redirect.follow cfg req redirected 19).isOk &&
      !(Registry.Redirect.follow cfg req redirected 20).isOk do throw (IO.userError "redirect count")
  let keys := Config.Layers.set cfg .global {bindings := [
    ("//repo.invalid/:certfile", .text "root.crt"), ("//repo.invalid/:keyfile", .text "root.key")]}
  unless Registry.Credentials.identity keys current == none &&
      Registry.Credentials.identity keys next == some ("root.crt", "root.key") &&
      Registry.Credentials.identity keys {next with scheme := "http"} == none do
    throw (IO.userError "closest auth scope masks parent client certificates")
  let partialCfg := Config.Layers.set {} .user {bindings := [
    ("//repo.invalid/:certfile", .text "root.crt")]}
  unless Registry.Credentials.identity partialCfg next == none do
    throw (IO.userError "client certificate without key")
  let proxy := Registry.Proxy.settings {} [("HTTP_PROXY", "http://local/"), ("NO_PROXY", "other.invalid")]
  unless Registry.Proxy.select proxy next == none &&
      Registry.Proxy.select proxy {next with scheme := "http"} == some "http://local/" &&
      Registry.Proxy.select {proxy with noProxy := [".invalid"], explicit := "override"} next == none &&
      !Registry.Proxy.matchesHost "notexample.org" "example.org" do
    throw (IO.userError "proxy scheme or host selection")
  for raw in ["file:///etc", "http://local/\noutput = x", "http://x\\y", "socks5://local/"] do
    if (Registry.Proxy.address raw).isSome then throw (IO.userError "unsafe proxy URL")
  IO.println "HTTP metadata, cache identity and error fallback checks passed."

end Tests.Http
