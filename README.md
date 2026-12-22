# rubric.nvim

Render Markdown in Neovim, in place: the most complete Markdown support, with extensions such as Mermaid diagrams and
syntax-highlighted code blocks.

> Early development: nothing to install yet. The design and roadmap are in
> [issue #1](https://github.com/ksysoev/rubric.nvim/issues/1).

## Development

The tools are pinned with [mise](https://mise.jdx.dev): run `mise trust && mise install` once, then `mise run fmt`
and `mise run lint` (StyLua, selene and lua-language-server) before committing. `mise run test` runs the specs
(mini.test, in headless Neovim). [CONTRIBUTING.md](CONTRIBUTING.md) explains the tests, CI and the tooling.

## License

[MIT](LICENSE)
