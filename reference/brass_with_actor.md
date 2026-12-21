# Set the actor for audit rows

Every
[`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md)
call made while `code` runs records this actor. In a 'shiny' app, wrap a
handler's work with the logged-in user.

## Usage

``` r
brass_with_actor(actor, code)

brass_actor()
```

## Arguments

- actor:

  A user name (string), or a list with `username` and optionally
  `user_id`.

- code:

  A function with no arguments.

## Value

The value of `code`.

`brass_actor()`: the current actor list, or `NULL`.

## Examples

``` r
brass_with_actor("caissiere.test", function() brass_actor())
#> $username
#> [1] "caissiere.test"
#> 
```
