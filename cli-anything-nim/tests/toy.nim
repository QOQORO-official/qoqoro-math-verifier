## A toy harness used to test clikit itself: a counter project with a mutating command.
import cli_anything_nim/clikit
proc buildApp(): App =
  let app = App(name: "toy", version: "0.1.0", about: "Counter used to test clikit.", backend: "none (test double)")
  app.newProject = proc (): JsonNode = %*{"count": 0}
  app.describe = proc (c: Ctx): string = "count " & $c.project["count"].getInt
  app.commands.add Command(path: "count add", help: "Add N", args: @["n"], mutates: true,
    run: proc (c: Ctx): JsonNode =
      let p = c.project
      p["count"] = %(p["count"].getInt + c.argInt(0, "n"))
      c.setProject(p)
      %*{"count": p["count"]})
  app.commands.add Command(path: "count show", help: "Show the count", opts: @[flag("double", "show twice the count")],
    run: proc (c: Ctx): JsonNode = %*{"count": c.project["count"].getInt * (if c.has("double"): 2 else: 1)})
  app.commands.add Command(path: "boom", help: "Fails with a hint",
    run: proc (c: Ctx): JsonNode = fail("invalid", "it went boom", "try count add"))
  app.addBuiltins()
  app
quit buildApp().runMain()
