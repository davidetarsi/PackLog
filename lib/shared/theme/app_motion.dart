import 'package:flutter/animation.dart';

/// Durate e curve delle animazioni dell'app: un solo valore per ogni ruolo.
abstract final class AppMotion {
  /// Stato di un controllo: pillola, icona scelta, categoria.
  static const Duration fast = Duration(milliseconds: 150);

  /// Cambio di contenuto: barra, pila, campo.
  static const Duration medium = Duration(milliseconds: 200);

  /// Movimento di pagina: scroll, onboarding.
  static const Duration slow = Duration(milliseconds: 300);

  /// Transizione generica tra due stati.
  static const Curve standard = Curves.easeInOut;

  /// Elemento che entra e si posa.
  static const Curve emphasized = Curves.easeOutCubic;

  /// Andamento costante: la sfocatura del bordo in fondo, che cresce in modo
  /// uniforme verso il bordo dello schermo.
  static const Curve linear = Curves.linear;

  /// Attesa della valigia: quanto resta acceso almeno ogni passo, anche se la
  /// valigia è già arrivata.
  static const Duration stepReadMin = Duration(seconds: 1);

  /// Attesa della valigia: quanto resta visibile almeno la riga di un passo
  /// chiuso prima che si accenda il successivo.
  static const Duration stepResultMin = Duration(milliseconds: 800);

  /// Foglio per riempire un posto: l'attesa fra l'ultima riga entrata (a
  /// copie finite) e la chiusura, per vedere l'oggetto appena scritto.
  static const Duration slotSheetCloseDelay = Duration(milliseconds: 200);

  /// Dopo un tocco su un bottone, i tocchi successivi si ignorano per questo
  /// tempo: un doppio tocco involontario non avvia l'azione due volte.
  static const Duration tapCooldown = Duration(milliseconds: 500);
}
