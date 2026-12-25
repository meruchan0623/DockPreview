enum LocalizedStrings {
    private struct Translation {
        let german: String
        let spanish: String
        let french: String
        let korean: String
        let portuguese: String
    }

    static func translation(for english: String, language: Preferences.Language) -> String? {
        guard let translation = entries[english] else { return nil }
        switch language {
        case .german: return translation.german
        case .spanish: return translation.spanish
        case .french: return translation.french
        case .korean: return translation.korean
        case .portuguese: return translation.portuguese
        default: return nil
        }
    }

    private static let entries: [String: Translation] = [
        "DockPreview Settings": .init(
            german: "DockPreview-Einstellungen", spanish: "Ajustes de DockPreview",
            french: "Réglages de DockPreview", korean: "DockPreview 설정", portuguese: "Definições do DockPreview"
        ),
        "Startup & Display": .init(
            german: "Start und Anzeige", spanish: "Inicio y visualización",
            french: "Démarrage et affichage", korean: "시작 및 표시", portuguese: "Arranque e apresentação"
        ),
        "Launch at login": .init(
            german: "Bei der Anmeldung öffnen", spanish: "Abrir al iniciar sesión",
            french: "Ouvrir à la connexion", korean: "로그인 시 실행", portuguese: "Abrir ao iniciar sessão"
        ),
        "Approve in System Settings": .init(
            german: "In den Systemeinstellungen erlauben", spanish: "Autorizar en Ajustes del Sistema",
            french: "Autoriser dans Réglages Système", korean: "시스템 설정에서 승인", portuguese: "Autorizar nas Definições do Sistema"
        ),
        "Couldn’t change launch at login": .init(
            german: "Anmeldeoption konnte nicht geändert werden", spanish: "No se pudo cambiar el inicio de sesión",
            french: "Impossible de modifier l’ouverture à la connexion", korean: "로그인 시 실행 설정을 변경할 수 없음",
            portuguese: "Não foi possível alterar a abertura ao iniciar sessão"
        ),
        "Try again or review Login Items in System Settings.": .init(
            german: "Versuche es erneut oder prüfe die Anmeldeobjekte in den Systemeinstellungen.",
            spanish: "Inténtalo de nuevo o revisa los ítems de inicio en Ajustes del Sistema.",
            french: "Réessayez ou vérifiez les éléments d’ouverture dans Réglages Système.",
            korean: "다시 시도하거나 시스템 설정에서 로그인 항목을 확인하세요.",
            portuguese: "Tente novamente ou verifique os elementos de início de sessão nas Definições do Sistema."
        ),
        "OK": .init(german: "OK", spanish: "Aceptar", french: "OK", korean: "확인", portuguese: "OK"),
        "Show menu bar icon": .init(
            german: "Symbol in der Menüleiste anzeigen", spanish: "Mostrar icono en la barra de menús",
            french: "Afficher l’icône dans la barre des menus", korean: "메뉴 막대에 아이콘 표시",
            portuguese: "Mostrar ícone na barra de menus"
        ),
        "Peek at window on thumbnail hover": .init(
            german: "Fenstervorschau beim Zeigen auf das Miniaturbild",
            spanish: "Previsualizar la ventana al pasar por la miniatura",
            french: "Aperçu de la fenêtre au survol de la miniature",
            korean: "썸네일에 마우스를 올리면 창 미리 보기",
            portuguese: "Pré-visualizar a janela ao passar sobre a miniatura"
        ),
        "Click Dock icon to minimize or restore": .init(
            german: "Fenster per Dock-Symbol minimieren oder wiederherstellen",
            spanish: "Minimizar o restaurar con un clic en el icono del Dock",
            french: "Minimiser ou rétablir la fenêtre en cliquant sur l’icône du Dock",
            korean: "Dock 아이콘을 클릭해 윈도우 최소화 또는 복원",
            portuguese: "Minimizar ou restaurar a janela com um clique no ícone do Dock"
        ),
        "Applies to apps with one window": .init(
            german: "Gilt für Apps mit nur einem Fenster", spanish: "Solo para apps con una ventana",
            french: "Pour les apps avec une seule fenêtre", korean: "윈도우가 하나뿐인 앱에만 적용",
            portuguese: "Apenas para aplicações com uma janela"
        ),
        "Preview delay": .init(
            german: "Vorschauverzögerung", spanish: "Retardo de vista previa",
            french: "Délai d’aperçu", korean: "미리보기 지연", portuguese: "Atraso da pré-visualização"
        ),
        "Dismissal delay": .init(
            german: "Ausblendverzögerung", spanish: "Retardo al ocultar",
            french: "Délai de masquage", korean: "미리보기 숨김 지연", portuguese: "Atraso ao ocultar"
        ),
        "Window size": .init(
            german: "Fenstergröße", spanish: "Tamaño de ventana",
            french: "Taille des fenêtres", korean: "윈도우 크기", portuguese: "Tamanho da janela"
        ),
        "Window title size": .init(
            german: "Schriftgröße der Fenstertitel", spanish: "Tamaño del título de ventana",
            french: "Taille du titre de fenêtre", korean: "윈도우 제목 글자 크기", portuguese: "Tamanho do título da janela"
        ),
        "Close Window": .init(
            german: "Fenster schließen", spanish: "Cerrar ventana",
            french: "Fermer la fenêtre", korean: "윈도우 닫기", portuguese: "Fechar janela"
        ),
        "Language": .init(german: "Sprache", spanish: "Idioma", french: "Langue", korean: "언어", portuguese: "Idioma"),
        "Appearance": .init(
            german: "Erscheinungsbild", spanish: "Aspecto",
            french: "Apparence", korean: "화면 모드", portuguese: "Aspeto"
        ),
        "Window display mode": .init(
            german: "Fensterdarstellung", spanish: "Modo de visualización",
            french: "Mode d’affichage", korean: "윈도우 표시 방식", portuguese: "Modo de apresentação"
        ),
        "Default size": .init(
            german: "Standardgröße", spanish: "Tamaño por omisión",
            french: "Taille par défaut", korean: "기본 크기", portuguese: "Tamanho predefinido"
        ),
        "Follow system": .init(
            german: "Systemsprache", spanish: "Idioma del sistema",
            french: "Langue du système", korean: "시스템 언어", portuguese: "Idioma do sistema"
        ),
        "Automatic": .init(german: "Automatisch", spanish: "Automático", french: "Automatique", korean: "자동", portuguese: "Automático"),
        "Light": .init(german: "Hell", spanish: "Claro", french: "Clair", korean: "라이트", portuguese: "Claro"),
        "Dark": .init(german: "Dunkel", spanish: "Oscuro", french: "Sombre", korean: "다크", portuguese: "Escuro"),
        "Scale & Align Left": .init(
            german: "Skalieren und links ausrichten", spanish: "Escalar y alinear a la izquierda",
            french: "Ajuster et aligner à gauche", korean: "크기 조절 및 왼쪽 정렬", portuguese: "Redimensionar e alinhar à esquerda"
        ),
        "Scale & Align Right": .init(
            german: "Skalieren und rechts ausrichten", spanish: "Escalar y alinear a la derecha",
            french: "Ajuster et aligner à droite", korean: "크기 조절 및 오른쪽 정렬", portuguese: "Redimensionar e alinhar à direita"
        ),
        "Scale & Center": .init(
            german: "Skalieren und zentrieren", spanish: "Escalar y centrar",
            french: "Ajuster et centrer", korean: "크기 조절 및 가운데 정렬", portuguese: "Redimensionar e centrar"
        ),
        "Scale & Fill": .init(
            german: "Skalieren und füllen", spanish: "Escalar y rellenar",
            french: "Ajuster et remplir", korean: "크기 조절 및 채우기", portuguese: "Redimensionar e preencher"
        ),
        "Stretch & Fill": .init(
            german: "Strecken und füllen", spanish: "Estirar y rellenar",
            french: "Étendre pour remplir", korean: "늘려서 채우기", portuguese: "Esticar e preencher"
        ),
        "Settings…": .init(
            german: "Einstellungen …", spanish: "Ajustes…",
            french: "Réglages…", korean: "설정…", portuguese: "Definições…"
        ),
        "Quit DockPreview": .init(
            german: "DockPreview beenden", spanish: "Salir de DockPreview",
            french: "Quitter DockPreview", korean: "DockPreview 종료", portuguese: "Sair do DockPreview"
        ),
        "Allow Accessibility to preview Dock windows": .init(
            german: "Bedienungshilfen für die Dock-Fenstervorschau erlauben",
            spanish: "Permite la accesibilidad para previsualizar ventanas del Dock",
            french: "Autorisez l’accessibilité pour afficher les aperçus des fenêtres du Dock",
            korean: "Dock 윈도우 미리 보기에 손쉬운 사용 허용",
            portuguese: "Permita a acessibilidade para pré-visualizar janelas a partir da Dock"
        ),
        "DockPreview uses Accessibility to identify the Dock icon under your pointer and bring the selected window forward.": .init(
            german: "DockPreview verwendet die Bedienungshilfen, um das Dock-Symbol unter dem Zeiger zu erkennen und das ausgewählte Fenster in den Vordergrund zu holen.",
            spanish: "DockPreview usa la accesibilidad para detectar el icono del Dock bajo el puntero y traer al frente la ventana seleccionada.",
            french: "DockPreview utilise l’accessibilité pour identifier l’icône du Dock sous le pointeur et placer la fenêtre sélectionnée au premier plan.",
            korean: "DockPreview는 손쉬운 사용 기능으로 포인터 아래의 Dock 아이콘을 식별하고 선택한 윈도우를 앞으로 가져옵니다.",
            portuguese: "O DockPreview usa a acessibilidade para identificar o ícone da Dock sob o ponteiro e trazer a janela selecionada para primeiro plano."
        ),
        "Allow…": .init(german: "Erlauben …", spanish: "Permitir…", french: "Autoriser…", korean: "허용…", portuguese: "Permitir…"),
        "Later": .init(german: "Später", spanish: "Más tarde", french: "Plus tard", korean: "나중에", portuguese: "Mais tarde"),
        "Untitled Window": .init(
            german: "Fenster ohne Titel", spanish: "Ventana sin título",
            french: "Fenêtre sans titre", korean: "제목 없는 윈도우", portuguese: "Janela sem título"
        ),
        "Loading windows…": .init(
            german: "Fenster werden geladen …", spanish: "Cargando ventanas…",
            french: "Chargement des fenêtres…", korean: "윈도우 불러오는 중…", portuguese: "A carregar janelas…"
        ),
        "Allow Screen Recording to see window previews.": .init(
            german: "Erlaube die Bildschirmaufnahme, um Fenstervorschauen zu sehen.",
            spanish: "Permite la grabación de pantalla para ver las vistas previas.",
            french: "Autorisez l’enregistrement de l’écran pour voir les aperçus des fenêtres.",
            korean: "윈도우를 미리 보려면 화면 기록을 허용하세요.",
            portuguese: "Permita a gravação do ecrã para ver as pré-visualizações das janelas."
        ),
        "Couldn’t read these windows.": .init(
            german: "Diese Fenster konnten nicht geladen werden.", spanish: "No se pudieron leer estas ventanas.",
            french: "Impossible de lire ces fenêtres.", korean: "이 윈도우를 읽을 수 없습니다.",
            portuguese: "Não foi possível ler estas janelas."
        ),
        "Retry": .init(german: "Erneut versuchen", spanish: "Reintentar", french: "Réessayer", korean: "다시 시도", portuguese: "Tentar novamente"),
        "Couldn’t select this window.": .init(
            german: "Dieses Fenster konnte nicht ausgewählt werden.", spanish: "No se pudo seleccionar esta ventana.",
            french: "Impossible de sélectionner cette fenêtre.", korean: "이 윈도우를 선택할 수 없습니다.",
            portuguese: "Não foi possível selecionar esta janela."
        ),
        "Refresh": .init(german: "Aktualisieren", spanish: "Actualizar", french: "Actualiser", korean: "새로 고침", portuguese: "Atualizar")
    ]
}
