# Il plugin google_mlkit_text_recognition sa costruire riconoscitori per cinese,
# devanagari, giapponese e coreano, ma quelle librerie sono dipendenze separate e
# l'app non le include: usa solo l'alfabeto latino
# (MlKitOcrService, TextRecognitionScript.latin).
#
# Senza queste righe R8 interrompe la build release per classi mancanti. Sono
# esattamente le regole che R8 suggerisce in
# build/app/outputs/mapping/release/missing_rules.txt.
#
# Se un domani servisse un altro alfabeto, va aggiunta la dipendenza corrispondente
# (com.google.mlkit:text-recognition-<alfabeto>) e va togliuta la riga relativa.
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
