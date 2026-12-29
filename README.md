# Label Wizard

Fills in a label template and saves it as a PDF with the page size of the label,
for thermal label printers such as the NIIMBOT B4.

## Build and run

Needs FPC 3.3.1 or newer (for its YAML parser) and Lazarus:

    lazbuild src/labelwizard.lpi
    bin/labelwizard

| Directory | Contents |
|---|---|
| `src/` | Source code and Lazarus project |
| `lib/` | Compiled units, per target; safe to delete |
| `bin/` | The program with its `config.yaml`, `templates/` and `remembered.json` |

The project uses the Qt6 widgetset (needs `libQt6Pas`), because with GTK2 the
first click on a button after typing in a multi-line field is lost. On Windows
or macOS, remove that override in Project Options > Additions and Overrides.

Making the PDF needs Chrome, Chromium, Edge or Brave. To install the
program elsewhere, copy the whole `bin/` directory.

When printing, choose the matching label size and 100% / "actual size".

## Adding a label size

Edit `bin/config.yaml` (button "Edit config"), then press "Reload":

    sizes:
      60x40:            # width x height in mm
        - text          # templates/text.html + text.yaml

## Adding a template

A template is two files of the same name in `bin/templates/`. List the name under
one or more sizes in `config.yaml`, then press "Reload".

### NAME.yaml: the fields

The form shows these fields, in this order.

    receiver_address:
      type: text
      lines: 3
    items:
      type: table
      columns:
        item:
        quantity:
          default: 1

| Type | Options |
|---|---|
| `text` | `label`, `default`, `lines` (default 1), `remember` (kept in `remembered.json`) |
| `table` | `label`, `columns` (required); each column can have a `label` and a `default` for blank cells |

Without a `label`, the form shows the name: `receiver_name` becomes "Receiver name".
Fields with the same name in several templates share their value, so switching
templates keeps what was typed.

### NAME.html: the label

Refer to the fields by name:

| In the HTML | Result |
|---|---|
| `{{receiver_name}}` | Value of a text field |
| `{{#items}}{{item}} x{{quantity}}<br>{{/items}}` | Repeated for every row of a table |

Settings on the `<body>` tag:

    <body data-margin="3" data-min-pt="6" data-max-pt="16">

`data-margin` is the margin in mm. The text size starts at `data-max-pt` and
shrinks until everything fits on one label, down to `data-min-pt`; anything
beyond that continues on another label, and the program says so. For this to
work, give sizes in `em`, not `pt` or `px`. Without `data-max-pt` the text size
is left alone.

Images can be linked relative to `bin/templates/`: `<img src="logo.png">`. Use pure
black on white, since the printer has no grey.
