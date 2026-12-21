# The model behind the assistant

Every platform names its model once, in its configuration, and
[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
uses it. The default is Posit AI's free trial
([`ellmer::chat_posit()`](https://ellmer.tidyverse.org/reference/chat_posit.html)):
the first use opens a browser to sign in with a Posit account and the
token is then cached. The free trial is once per account; after it Posit
answers "402 Payment Required" until the account has a Pro plan, and a
paid provider or a local model is the alternative. Paid providers and
local models are a setting away; see `brass_chat_providers()`.

## Usage

``` r
brass_chat_client(client = NULL)

brass_chat_providers()
```

## Arguments

- client:

  `"posit"`, a `"provider/model"` string, or an 'ellmer' chat object.

## Value

`brass_chat_client()`: the setting, as 'querychat' accepts it (a string,
or the chat object).

`brass_chat_providers()`: one row per supported provider, with the
setting to use, whether it costs money, where the data goes and the
credential it needs.

## Details

The setting is read, in order, from `client`, the option
`brassdb.chat_client` and the variable `BRASSDB_CHAT_CLIENT` (for
example `BRASSDB_CHAT_CLIENT=anthropic/claude-sonnet-5-5` in the
platform's `.Renviron`).

## Examples

``` r
brass_chat_client()
#> [1] "posit"
brass_chat_client("anthropic/claude-sonnet-5-5")
#> [1] "anthropic/claude-sonnet-5-5"
brass_chat_providers()
#>                     setting                              provider
#> 1                     posit Posit AI (free trial, then Posit Pro)
#> 2                 anthropic                             Anthropic
#> 3                    openai                                OpenAI
#> 4             google_gemini                         Google Gemini
#> 5 azure_openai/<deployment>       Azure OpenAI (private instance)
#> 6       aws_bedrock/<model>        AWS Bedrock (private instance)
#> 7            ollama/<model>                  Ollama (local model)
#>                                     cost data_leaves_site
#> 1 free trial once per account, then paid             TRUE
#> 2                                   paid             TRUE
#> 3                                   paid             TRUE
#> 4                                   paid             TRUE
#> 5                                   paid             TRUE
#> 6                                   paid             TRUE
#> 7                    free (own hardware)            FALSE
#>                                      credential
#> 1 Posit account (browser sign-in, token cached)
#> 2                             ANTHROPIC_API_KEY
#> 3                                OPENAI_API_KEY
#> 4                                GEMINI_API_KEY
#> 5  AZURE_OPENAI_API_KEY + AZURE_OPENAI_ENDPOINT
#> 6                               AWS credentials
#> 7              none (OLLAMA server on the site)
```
