# Ask your data

[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
gives a platform an assistant: a user types a question in plain words, a
language model writes the SQL, BrassDB runs it, and the result comes
back as a reactive data frame. It is built on the
[querychat](https://posit-dev.github.io/querychat/) package; BrassDB
supplies the part that decides what the SQL may touch and records what
it did.

The chunks below run on a temporary SQLite file and never call a model.

## What the assistant may read

The assistant reads only the tables you list. Everything else, and every
`brass_*` table, is refused by name.

``` r

library(BrassDB)
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db"), clinic_id = 1))
brass_execute("CREATE TABLE doctors (id INTEGER PRIMARY KEY, name TEXT, service TEXT)")
#> [1] 0
brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, clinic_id INTEGER, doctor_id INTEGER REFERENCES doctors(id),
               day TEXT, patient TEXT, fee REAL)")
#> [1] 0
brass_execute("INSERT INTO doctors (name, service) VALUES ('Ouedraogo', 'pediatrics'), ('Kabore', 'surgery')")
#> [1] 2
brass_execute("INSERT INTO visits (clinic_id, doctor_id, day, patient, fee) VALUES
               (1, 1, '2027-01-02', 'A. Sanou', 5000), (1, 2, '2027-01-02', 'I. Traore', 15000),
               (2, 1, '2027-01-03', 'M. Zongo', 5000)")
#> [1] 3
brass_chat_setup()   # the log table; on PostgreSQL also the read-only role
```

Every statement the model writes passes
[`brass_chat_check_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_check_sql.md)
first:

``` r

brass_chat_check_sql("SELECT day, SUM(fee) FROM visits GROUP BY day", allowed = "visits")
try(brass_chat_check_sql("WITH x AS (DELETE FROM visits RETURNING *) SELECT * FROM x", allowed = "visits"))
#> Error : The query uses DELETE, RETURNING, which is not accepted: questions are answered with read-only SELECT queries.
try(brass_chat_check_sql("SELECT set_config('brass.clinic_id', '2', true)", allowed = "visits"))
#> Error : The query uses set_config, which is not available to the assistant.
```

Then it runs read-only (a read-only transaction on PostgreSQL,
`PRAGMA query_only` on SQLite), scoped to the user’s clinic, with a row
cap, and on PostgreSQL under a role that can only `SELECT` the listed
tables:

``` r

# in a migration, on PostgreSQL
brass_chat_setup(tables = c("visits", "doctors"), role = "clinic_ask")
```

## The data source

[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
builds the querychat object; underneath, each table is a
[`brass_chat_source()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_source_spec.md):

``` r

spec <- brass_chat_source_spec(c("visits", "doctors"), hide_columns = list(visits = "patient"))
src <- brass_chat_source("visits", spec)
src$execute_query("SELECT doctor_id, COUNT(*) AS n, SUM(fee) AS total FROM visits GROUP BY doctor_id")
#>   doctor_id n total
#> 1         1 1  5000
#> 2         2 1 15000
```

Only clinic 1’s rows came back (the pool’s clinic), and `patient` is not
there: `hide_columns` removed it. With privacy on, the schema the model
receives has no values at all:

``` r

cat(src$get_schema_result()$text)
#> Table: "visits"
#> Columns:
#> - id (INTEGER)
#> - clinic_id (INTEGER)
#> - doctor_id (INTEGER)
#> - day (TEXT)
#> - fee (FLOAT)
```

## Context: dictionary and greeting

The model writes better SQL when it knows what tables and columns mean.
[`brass_chat_dictionary()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_dictionary.md)
drafts a dictionary from the database itself (types, keys, joins); you
add descriptions, the values of coded columns and the clinic’s own
words:

``` r

dict <- brass_chat_dictionary(c("visits", "doctors"))
str(dict$relationships)
#> List of 1
#>  $ :List of 3
#>   ..$ description: chr "Each visits row refers to one doctors row."
#>   ..$ cardinality: chr "many-to-one"
#>   ..$ join       : chr "visits.doctor_id = doctors.id"
```

``` yaml
# assistant/dictionary.yml, after review
tables:
  visits:
    description: One row per consultation.
    columns:
      - name: fee
        type: number(quantity)
        description: Fee paid, in CFA francs.
  doctors:
    columns:
      - name: service
        type: enum
        values: [pediatrics, surgery, maternity]
glossary:
  consultation: A row of visits.
```

The greeting is written without calling the model, in French or English,
or read from a reviewed file:

``` r

cat(brass_chat_greeting(c("visits", "doctors"), language = "fr"))
#> Bonjour ! Posez une question sur les données en langage courant ; je la traduis en requête SQL et le résultat s'affiche à l'écran.
#> 
#> Tables disponibles : visits, doctors.
#> 
#> ##### Filtrer et trier
#> * <span class="suggestion">Montre les 50 dernières lignes de visits</span>
#> * <span class="suggestion">Trie visits du plus récent au plus ancien</span>
#> 
#> Je ne vois jamais les lignes elles-mêmes : seulement la structure des tables. La requête utilisée reste visible.
```

## Models

The model is a setting, `BRASSDB_CHAT_CLIENT`, read by
[`brass_chat_client()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md).
The default, `"posit"`, is Posit AI’s free trial: the first use opens a
browser to sign in with a Posit account. Paid providers and local models
are one setting away:

``` r

brass_chat_providers()[, c("setting", "cost", "data_leaves_site", "credential")]
#>                     setting                                   cost
#> 1                     posit free trial once per account, then paid
#> 2                 anthropic                                   paid
#> 3                    openai                                   paid
#> 4             google_gemini                                   paid
#> 5 azure_openai/<deployment>                                   paid
#> 6       aws_bedrock/<model>                                   paid
#> 7            ollama/<model>                    free (own hardware)
#>   data_leaves_site                                    credential
#> 1             TRUE Posit account (browser sign-in, token cached)
#> 2             TRUE                             ANTHROPIC_API_KEY
#> 3             TRUE                                OPENAI_API_KEY
#> 4             TRUE                                GEMINI_API_KEY
#> 5             TRUE  AZURE_OPENAI_API_KEY + AZURE_OPENAI_ENDPOINT
#> 6             TRUE                               AWS credentials
#> 7            FALSE              none (OLLAMA server on the site)
```

``` sh
# .Renviron of the platform
BRASSDB_CHAT_CLIENT=anthropic/claude-sonnet-5-5
ANTHROPIC_API_KEY=...
```

[`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
reports whether the model is named, its key present and how many
statements failed;
[`brass_chat_ping()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_status.md)
asks the model for one word.

## In the app

``` r

qc <- brass_chat(c("visits", "doctors"), data_dict = "assistant/dictionary.yml",
                 greeting = "assistant/greeting.fr.md", language = "fr")

ui <- bslib::page_sidebar(
  sidebar = brass_chat_ui(qc, "sidebar"),
  bslib::card(shiny::tableOutput("table"))
)

server <- function(input, output, session) {
  vals <- brass_chat_server(qc, actor = session$user, clinic_id = 1)
  output$table <- shiny::renderTable(vals$df())
}
```

`vals$df()`, `vals$sql()` and `vals$title()` are reactive: a filter the
user asks for (“only surgery, newest first”) updates every output that
reads them. A platform made by
[`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
has this page already (“Ask the data”); set `PLATFORM_ASSISTANT=on` to
show it.

## Privacy

With `privacy = TRUE` (the default) the model sees the table structure
and the question, never a row: the schema carries no value ranges or
category lists (except values you declare in the dictionary), only the
filter tool is offered, and error messages lose any quoted value.
`privacy = FALSE` adds the `query` tool, which sends results to the
model so it can explain them, and `visualize`, which draws charts inline
and sends the model a picture of the chart. Switch it off only where the
data may leave the site, and with BrassDB.enterprise, only for the roles
allowed to.

File attachments and stored conversation history are off: a file goes to
the model whatever the privacy setting, and on a shared clinic computer
the next user would see the previous one’s conversation.

## The record

``` r

brass_chat_history()[, c("username", "clinic_id", "kind", "status", "rows_returned", "sql_text")]
#>   username clinic_id  kind status rows_returned
#> 1     <NA>         1 query     ok             2
#>                                                                            sql_text
#> 1 SELECT doctor_id, COUNT(*) AS n, SUM(fee) AS total FROM visits GROUP BY doctor_id
```
