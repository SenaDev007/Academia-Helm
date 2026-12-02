/**
 * FAQ Data for Chatbot - Academia Helm
 * 
 * Base de connaissances structurée pour le chatbot de support
 * Utilisable tel quel (clé → réponse)
 */

export interface FAQQuestion {
  q: string;
  a: string;
}

export interface FAQCategory {
  title: string;
  questions: FAQQuestion[];
}

export interface FAQData {
  about: FAQCategory;
  trial: FAQCategory;
  subscription: FAQCategory;
  billing: FAQCategory;
  groups: FAQCategory;
  payment: FAQCategory;
  ai: FAQCategory;
  security: FAQCategory;
  features?: FAQCategory; // Optionnel pour compatibilité
  contact?: FAQCategory; // Optionnel pour compatibilité
}

export const faqData: FAQData = {
  about: {
    title: "🏫 À propos d'Academia Helm",
    questions: [
      {
        q: "Qu'est-ce qu'Academia Helm ?",
        a: "🎓 Academia Helm est une plateforme SaaS complète de gestion scolaire (administration, finances, pédagogie, RH), conçue pour les écoles africaines modernes."
      },
      {
        q: "À qui s'adresse la plateforme ?",
        a: "🏫 Academia Helm s'adresse aux directeurs, promoteurs et équipes administratives d'écoles privées ou publiques."
      },
      {
        q: "Est-ce une application installable ?",
        a: "🌍 Academia Helm est une application web SaaS utilisable en ligne et hors ligne. Les données sont synchronisées automatiquement dès que la connexion est rétablie."
      }
    ]
  },
  trial: {
    title: "🧪 Démarrage & 30 jours offerts",
    questions: [
      {
        q: "Comment démarre Academia Helm ?",
        a: "🧪 Après l'activation (frais uniques de 500 000 FCFA à la signature), vous bénéficiez de 30 jours d'exploitation réelle sans abonnement à payer."
      },
      {
        q: "Que puis-je faire pendant ces 30 jours ?",
        a: "🤖 Vous exploitez la plateforme complète (27 modules) avec vos vraies données, accompagné par ATLAS."
      },
      {
        q: "Puis-je utiliser mes vraies données ?",
        a: "🔒 Oui. Dès l'activation, vous travaillez sur vos vraies données : sous-domaine, modules complets, mode offline et accès aux IA."
      }
    ]
  },
  subscription: {
    title: "💼 Frais d'activation",
    questions: [
      {
        q: "Pourquoi des frais d'activation ?",
        a: "🚀 Ils permettent l'activation réelle de votre établissement : données réelles, sous-domaine, modules complets, mode offline et accès aux IA. Frais uniques de 500 000 FCFA, quel que soit le plan."
      },
      {
        q: "Est-ce payé une seule fois ?",
        a: "✅ Oui. Les frais d'activation (500 000 FCFA) sont payés une seule fois à la signature, quel que soit le plan."
      }
    ]
  },
  billing: {
    title: "💰 Abonnements",
    questions: [
      {
        q: "Quand commence l'abonnement ?",
        a: "⏳ Après la souscription initiale, vous bénéficiez de 30 jours d'exploitation réelle sans abonnement à payer. L'abonnement commence après ces 30 jours."
      },
      {
        q: "Comment fonctionne le cycle de facturation ?",
        a: "💡 Facturation annuelle uniquement. Le montant annuel dépend de l'effectif : Helm Essentiel 50 000 (1–50 élèves), Helm Croissance 75 000 (51–150), Helm Performance 100 000 (151–400), Helm Institution 150 000 (401 et plus)."
      }
    ]
  },
  groups: {
    title: "🏫 Groupes scolaires",
    questions: [
      {
        q: "J'ai 2 écoles, combien je paie ?",
        a: "🏫🏫 L'activation est dégressive : 500 000 FCFA pour la 1re école, 425 000 (−15 %) pour la 2e, 400 000 (−20 %) pour la 3e, 375 000 (−25 %) pour la 4e. Les frais annuels restent au tarif plein pour chaque école, selon sa tranche d'effectif."
      },
      {
        q: "J'ai 3 écoles ou plus, comment ça fonctionne ?",
        a: "📄 Jusqu'à 4 écoles, le barème d'activation dégressif s'applique automatiquement (500 000 / 425 000 / 400 000 / 375 000 FCFA). À partir de 5 écoles, tarification négociée avec une offre personnalisée."
      }
    ]
  },
  payment: {
    title: "💳 Paiement & Fedapay",
    questions: [
      {
        q: "Y a-t-il un prélèvement automatique ?",
        a: "❌ Non. Il n'y a aucun prélèvement automatique. Les paiements se font manuellement via Fedapay."
      },
      {
        q: "Vais-je recevoir des rappels ?",
        a: "⏰ Oui. Vous recevez des rappels automatiques à J-7, J-3 et 24h avant échéance."
      }
    ]
  },
  ai: {
    title: "🤖 IA — ORION & ATLAS",
    questions: [
      {
        q: "ORION et ATLAS sont-ils inclus ?",
        a: "✨ Oui. ORION et ATLAS sont inclus sans surcoût."
      },
      {
        q: "L'IA prend-elle des décisions ?",
        a: "🔐 Non. Les IA assistent et analysent, mais ne modifient jamais vos données."
      }
    ]
  },
  security: {
    title: "🔒 Sécurité & données",
    questions: [
      {
        q: "Que se passe-t-il si je ne paie pas ?",
        a: "🔒 Vos données sont conservées. L'accès est suspendu jusqu'au paiement."
      }
    ]
  }
};

