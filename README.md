# Tonwerk

Eigenständiger Navidrome-/Subsonic-Player für iOS 18 und neuer. Keine Abhängigkeiten, SwiftUI und AVFoundation.

Der Workflow `IPA` baut bei jedem Push eine unsignierte IPA und testet die App im Simulator gegen einen echten
Navidrome-Server. Sind die Tests bestanden, liegt die `.ipa` direkt unter Releases. Zum Installieren mit AltStore, SideStore oder Sideloadly signieren.
