import Vnpm.Package.GitRemote

namespace Tests.GitRemote

open Vnpm.Package.GitRemote

def run : IO Unit := do
  for proto in ["git", "http", "https"] do
    for host in ["a.example.test", "127.0.0.1:8080", "[::1]", "[2001:db8::1]:65535"] do
      let raw := proto ++ "://" ++ host ++ "/~user/name-1.0.git"
      let some u := parse raw | throw (IO.userError raw)
      let g := {save := raw, fetch := some raw, attrs := {} : Vnpm.Package.Spec.Git}
      unless u.url == raw && u.transport.name == proto && u.authority == host &&
          u.path == "~user/name-1.0.git" && ((route false g).toOption == some (.fetch u)) &&
          (route true g).toOption.isNone do
        throw (IO.userError ("unexpected transport: " ++ raw))
    for host in ["", "-port", "a:0", "a:65536", "a:80:8", "a:-80", "a:", "x@y", "token:x@host",
        "a%40b", "a\tb", "a..b", "[::1]x", "[bad]", "[::1]:", "a\\b"] do
      let raw := proto ++ "://" ++ host ++ "/repo"
      if (parse raw).isSome then throw (IO.userError ("unexpected host: " ++ raw))
    for path in ["", ".", "/path", "a/..", "../b", "a//b", "a?query", "a#b", "a%2Fb", "a%00",
        "a b", "a\nb", "a\\b", "a:b", "a@b", "a\x00b", "b\x7f"] do
      let raw := proto ++ "://host/" ++ path
      if (parse raw).isSome then throw (IO.userError ("unexpected path: " ++ raw))
  for proto in ["ssh", "rsync", "ext", "file", "ftp", "unknown", "git+https", "-git", ""] do
    if (parse (proto ++ "://host/repo")).isSome then throw (IO.userError ("unexpected scheme: " ++ proto))
  let some u := parse "https://host/a" | throw (IO.userError "Git cache fixture")
  let other := {u with path := "b"}
  let c := insert (insert [] u 1 "old") u 100 "new"
  unless lookup c u 99 == none && lookup c u 300099 == some "new" && lookup c u 300100 == none &&
      lookup c other 100 == none && c.length == 1 do throw (IO.userError "Git ref lifetime")
  let a := String.ofList (List.replicate 40 'a')
  let b := String.ofList (List.replicate 40 'b')
  let some refs := references (a ++ "\trefs/tags/v1\n" ++ b ++ "\trefs/tags/v1^{}\n") |
    throw (IO.userError "Git refs")
  unless pin refs "v1" == b && pin refs "refs/tags/v1" == b && pin refs a == a &&
      pin refs "HEAD~1" == "HEAD~1" && (references "bad\tHEAD\n").isNone do
    throw (IO.userError "Git pinning")
  IO.println "Git endpoint, allowed protocols, credentials and offline checks passed."

end Tests.GitRemote
