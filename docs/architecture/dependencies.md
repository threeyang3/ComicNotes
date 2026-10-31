# ComicNotes dependency direction

```text
comicnotes_core
  <- annotations, library, sources, documents
database -> core + library + annotations
reader_core -> core + documents
reader -> reader_core + annotations
app -> all adapters and presentation packages
```

Core domain code has no Flutter or SQLite dependency. Storage adapters expose
random access through `comicnotes_sources`; document formats consume that
contract without knowing how a replica is stored. UI code does not execute SQL.
