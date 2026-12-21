# A greeting for the assistant, without calling the model

When the assistant opens, it greets the user with a few example
questions they can click. 'querychat' writes the greeting with the model
each time a user arrives unless it is given one, which costs a model
call per visit and gives a different text each time.
`brass_chat_greeting()` returns a greeting instead: the stored file when
there is one; otherwise text written from the table names, in French or
English, which
[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
uses by default. With `generate = TRUE` and a `qc` object, the model
drafts one (from the table structure only) and it is saved to `file` to
review and keep.

## Usage

``` r
brass_chat_greeting(
  tables,
  file = NULL,
  language = c("en", "fr"),
  privacy = TRUE,
  generate = FALSE,
  qc = NULL
)
```

## Arguments

- tables:

  Table names.

- file:

  A stored greeting (Markdown). Read when it exists; written when
  `generate = TRUE`.

- language:

  `"fr"` or `"en"`.

- privacy:

  `TRUE` suggests filters only (what the assistant can do with privacy
  on).

- generate:

  Ask the model for a greeting (needs `qc`).

- qc:

  A
  [`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
  object, for `generate = TRUE`.

## Value

The greeting (Markdown text).

## Details

Wrap a suggestion in `<span class="suggestion">...</span>`: clicking it
puts the text in the chat box.

## Examples

``` r
cat(brass_chat_greeting(c("visits", "invoices"), language = "fr"))
#> Bonjour ! Posez une question sur les données en langage courant ; je la traduis en requête SQL et le résultat s'affiche à l'écran.
#> 
#> Tables disponibles : visits, invoices.
#> 
#> ##### Filtrer et trier
#> * <span class="suggestion">Montre les 50 dernières lignes de visits</span>
#> * <span class="suggestion">Trie visits du plus récent au plus ancien</span>
#> 
#> Je ne vois jamais les lignes elles-mêmes : seulement la structure des tables. La requête utilisée reste visible.
```
