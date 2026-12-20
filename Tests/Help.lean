import Vnpm.Commands.Help

namespace Tests.Help

open Vnpm Vnpm.Help

def run : IO Unit := do
  -- test/lib/commands/help.js: sections, redirects, globs and strange man suffixes.
  let pages := [("man5", "install.5"), ("man1", "npm-install.1"),
    ("man5", "package-json.5"), ("man1", "npm-unpublish.1"), ("man1", "npm-uninstall.1"),
    ("man1", "config.1strange"), ("man5", "config.5"), ("man6", "config.6ssl")].filterMap
    fun (dir, file) => parsePage "/demo root" dir file
  unless pages.length == 8 do throw <| IO.userError "unexpected manual page parser rejection"
  for (sect, raw, file) in [(none, "i", "npm-install.1"), (some "5", "install", "install.5"),
      (none, "package.json", "package-json.5"), (none, "un*", "npm-uninstall.1"),
      (none, "?(un)publish", "npm-unpublish.1"), (none, "config", "config.5")] do
    let some page := select sect raw pages | throw <| IO.userError s!"not found: {raw}"
    unless page.path.endsWith ("/" ++ file) do throw <| IO.userError s!"wrong page: {page.path}"
  unless (select (some "7") "install" pages).isNone && (select none "../install" pages).isNone do
    throw <| IO.userError "page outside the requested section"
  unless encodeURI "file:////a b/测试.html" == "file:////a%20b/%E6%B5%8B%E8%AF%95.html" do
    throw <| IO.userError "incorrect UTF-8 URI encoding"
  for (pattern, name, want) in [("*", ".foo", false), ("*", "a/b", false),
      ("[!a-c]", "c", false), ("[1-9]??", "2pi", true), ("@(x|xy)", "xy", true),
      ("{ab,cd}*", "abc", true), ("a\\*", "a*", true), ("[", "[", true)] do
    unless Glob.segment pattern name == want do
      throw <| IO.userError s!"glob {pattern}, name {name}"
  IO.println "Manual page, viewer URI and path component tests passed."

end Tests.Help
