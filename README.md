# Tonwerk

Eigenständiger Navidrome-/Subsonic-Player für iOS 18 und neuer. Keine Abhängigkeiten, SwiftUI und AVFoundation.

Der Workflow `IPA` baut bei jedem Push auf `main` eine unsignierte IPA und legt sie direkt unter Releases ab. Die Tests im Simulator laufen
nur auf Wunsch: `gh workflow run IPA`. Zum Installieren mit AltStore, SideStore oder Sideloadly signieren.

Optional lässt sich ein eigener [Downtify](https://github.com/henriquesebastiao/downtify)-Server verbinden (Einstellungen → Downtify).
Suche und Links laden dann Musik auf den Server.
