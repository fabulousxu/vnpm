/- Keep the embedded text here so the Lake input targets invalidate only
   this module and its dependents when a script or resource changes. -/
namespace Vnpm.Assets

def npmEntry : String := include_str "../bin/npm-cli.js"
def npxEntry : String := include_str "../bin/npx-cli.js"
def launcher : String := include_str "../bin/launcher.cjs"
def exitHandler : String := include_str "../lib/cli/exit-handler.js"
def validateEngines : String := include_str "../lib/cli/validate-engines.js"
def arboristHelp : String := include_str "../resources/arborist-help.txt"
def completion : String := include_str "../resources/completion.sh"

end Vnpm.Assets
