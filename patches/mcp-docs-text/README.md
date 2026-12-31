# Page text of docs_get in structuredContent

SandMan's MCP tool `docs_get` returns the page as a text block and only `path` and `bytes` as
`structuredContent`. A client that hands the model only `structuredContent` when there is one (Claude Code does)
then shows no page at all. The patch adds the page there too, as `text`.

The other tools already have their data in `structuredContent`.
