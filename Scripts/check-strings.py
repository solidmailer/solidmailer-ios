"""Check both languages, format substitutions, and standard SwiftUI string literals."""
from pathlib import Path
import json
import re

app = Path(__file__).resolve().parent.parent / "App"
catalog = json.loads((app / "Resources/Localizable.xcstrings").read_text())
assert catalog["sourceLanguage"] == "en"
strings = catalog["strings"]
for key, item in strings.items():
    for lang in ("en", "de"):
        part = item["localizations"][lang]["stringUnit"]
        assert part["state"] == "translated" and part["value"].strip(), (key,lang)
        assert part["value"].count("@") == key.count("@"), (key,lang)
literal = r'(?:(?:mailString|PasswordField|recipient|serverField|Picker|TextField|SecureField|Button|Section|Label|Text|ContentUnavailableView|Toggle|DisclosureGroup|NavigationLink|Link|LabeledContent|navigationTitle|confirmationDialog|alert|accessibilityLabel|accessibilityHint|Menu)\(|localized:|prompt:)\s*"([^"\n]+)"'
for source in app.rglob("*.swift"):
    for text in re.findall(literal, source.read_text()):
        key = re.sub(r"\\\([^)]+\)", "%@", text)
        assert key in strings, (source.name, key)
print(f"{len(strings)} English and German strings checked")
