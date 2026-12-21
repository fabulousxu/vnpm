// A second, independent oracle for the tree after pending I/O completes.
// The normal CLI still runs without this preload, including process.exit.
const exit = process.exit.bind(process)
process.exit = (status = process.exitCode ?? 0) => {
  if (status !== 0) {
    return exit(status)
  }
  process.exit = exit
  process.once('beforeExit', code => exit(code))
}
