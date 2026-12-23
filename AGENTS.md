# RattleXML

Read [Rattle](../rattle/skills/rattle/SKILL.md) and then [AnTT](../rattle/skills/antt/SKILL.md) before editing Rattle sources, specifications or proofs. Check for `../rattle/rattle/build/rattle` before building the compiler from source.

Run `./check.sh` for the verified build, unit tests and stream tests. Run `./verify.sh` with Nokogiri installed for full core checks including mutation tests. Use `./check-rails.sh` for changes to the optional RattleRuby adapter. Keep commits small and focused, with tests covering each behavior.
