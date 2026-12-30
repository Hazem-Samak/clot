# Blood tests in this repository have a named top-level test declaration.
/^[[:space:]]*test[[:space:]]+"/ { count++ }
END {
    if (!count) exit 1
    print count
}
