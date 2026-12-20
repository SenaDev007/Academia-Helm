/**
 * ============================================================================
 * BILLING REMINDER SERVICE - MOTEUR RAPPELS AUTOMATIQUES
 * ============================================================================
 * 
 * Service pour envoyer des rappels automatiques :
 * - J-7 : 7 jours avant expiration
 * - J-3 : 3 jours avant expiration
 * - J-1 : 1 jour avant expiration
 * 
 * Features :
 * - Prévention doublons (BillingReminderLog)
 * - Multi-canal (SMS, WhatsApp, Email)
 * - Utilisation paramètres communication tenant
 * - Intégration ORION (RISK_NON_RENEWAL si J-1 ignoré)
 * - Audit complet
 * 
 * ============================================================================
 */

import { Injectable, Logger, Inject, forwardRef } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { scheduleBootCatchup } from '../../common/boot-catchup';
import { SmsService } from '../../auth/services/sms.service';
import { EmailService } from '../../communication/services/email.service';
import { WhatsAppService } from '../../communication/services/whatsapp.service';
import { OrionAlertsService } from '../../orion/services/orion-alerts.service';
import { PricingService } from './pricing.service';

@Injectable()
export class BillingReminderService {
  private readonly logger = new Logger(BillingReminderService.name);
  /** ⭐ STRICT §8 : garde anti-doublon in-process — 1 balayage max/jour. */
  private lastRemindersDay = '';

  constructor(
    private readonly prisma: PrismaService,
    private readonly configService: ConfigService,
    private readonly smsService: SmsService,
    private readonly emailService: EmailService,
    private readonly whatsappService: WhatsAppService,
    private readonly pricingService: PricingService,
    @Inject(forwardRef(() => OrionAlertsService))
    private readonly orionAlertsService?: OrionAlertsService,
  ) {}

  /**
   * ⭐ AUDIT SOMMEIL STRICT §8 (2026-12-20) — ex-@Cron(EVERY_DAY_AT_9AM) :
   *    rattrapage au BOOT uniquement (conteneur réveillé par un utilisateur ou
   *    un déploiement). Anti-doublon natif (billingReminderLog) + garde
   *    in-process : 1 balayage par jour et par process au maximum.
   */
  onApplicationBootstrap(): void {
    scheduleBootCatchup(this.logger, 'BillingReminders', 45_000, async () => {
      await this.checkAndSendReminders();
    });
  }

  async checkAndSendReminders() {
    // ⭐ STRICT §8 : un seul balayage par jour (boots répétés → skip)
    const today = new Date().toISOString().slice(0, 10);
    if (this.lastRemindersDay === today) {
      return;
    }
    this.lastRemindersDay = today;

    this.logger.log('🔔 Checking subscriptions for reminders...');

    const now = new Date();
    const reminders = {
      day7: 0,
      day3: 0,
      day1: 0,
      errors: 0,
    };

    try {
      // Récupérer toutes les souscriptions actives ou en trial
      const subscriptions = await this.prisma.subscription.findMany({
        where: {
          status: {
            in: ['TRIAL_ACTIVE', 'ACTIVE', 'GRACE'],
          },
        },
        include: {
          tenant: {
            include: {
              settingsCommunication: true,
            },
          },
          subscriptionPlan: true,
        },
      });

      for (const subscription of subscriptions) {
        try {
          const expirationDate = subscription.trialEnd || subscription.currentPeriodEnd;
          
          if (!expirationDate) {
            continue;
          }

          const daysUntilExpiration = Math.ceil(
            (expirationDate.getTime() - now.getTime()) / (1000 * 60 * 60 * 24)
          );

          // ⚠️ Récupérer les jours de rappel depuis PricingService (paramétrable)
          const reminderDays = await this.pricingService.getReminderDays();

          // J-7 (ou premier jour configuré)
          if (reminderDays.includes(7) && daysUntilExpiration === 7) {
            const sent = await this.sendReminder(subscription, 7, 'J-7');
            if (sent) reminders.day7++;
            else reminders.errors++;
          }

          // J-3 (ou deuxième jour configuré)
          if (reminderDays.includes(3) && daysUntilExpiration === 3) {
            const sent = await this.sendReminder(subscription, 3, 'J-3');
            if (sent) reminders.day3++;
            else reminders.errors++;
          }

          // J-1 (ou dernier jour configuré)
          if (reminderDays.includes(1) && daysUntilExpiration === 1) {
            const sent = await this.sendReminder(subscription, 1, 'J-1');
            if (sent) {
              reminders.day1++;
            } else {
              reminders.errors++;
              // ⚠️ Si J-1 échoue, émettre alerte ORION RISK_NON_RENEWAL
              await this.emitOrionRiskAlert(subscription);
            }
          }

          // Vérifier si J-1 a été ignoré (pas de réponse après envoi)
          if (daysUntilExpiration === 0) {
            await this.checkJ1Ignored(subscription);
          }
        } catch (error) {
          this.logger.error(
            `Error processing reminder for subscription ${subscription.id}:`,
            error
          );
          reminders.errors++;
        }
      }

      this.logger.log(
        `✅ Reminders sent - J-7: ${reminders.day7}, J-3: ${reminders.day3}, J-1: ${reminders.day1}, Errors: ${reminders.errors}`
      );

      return reminders;
    } catch (error) {
      this.logger.error('Error in checkAndSendReminders:', error);
      throw error;
    }
  }

  /**
   * Vérifie si J-1 a été ignoré (pas de renouvellement après envoi)
   */
  private async checkJ1Ignored(subscription: any) {
    // Vérifier si un rappel J-1 a été envoyé
    const j1Reminder = await this.prisma.billingReminderLog.findFirst({
      where: {
        subscriptionId: subscription.id,
        reminderType: 'J-1',
        daysRemaining: 1,
      },
      orderBy: {
        sentAt: 'desc',
      },
    });

    if (!j1Reminder) {
      return; // Pas de rappel J-1 envoyé
    }

    // Vérifier si le tenant a renouvelé depuis
    const hasRenewed = await this.prisma.billingEvent.findFirst({
      where: {
        tenantId: subscription.tenantId,
        type: 'RENEWAL',
        createdAt: {
          gte: j1Reminder.sentAt,
        },
      },
    });

    if (!hasRenewed) {
      // J-1 ignoré → émettre alerte ORION RISK_NON_RENEWAL
      this.logger.warn(
        `⚠️  J-1 reminder ignored for tenant ${subscription.tenantId} - Emitting ORION RISK_NON_RENEWAL alert`
      );
      await this.emitOrionRiskAlert(subscription, 'J-1_IGNORED');
    }
  }

  /**
   * Émet une alerte ORION RISK_NON_RENEWAL
   * 
   * ⚠️ CRITIQUE : Si tenant ignore J-1 → ORION_FLAG = RISK_NON_RENEWAL
   */
  private async emitOrionRiskAlert(
    subscription: any,
    reason: string = 'J-1_FAILED',
  ) {
    try {
      const tenant = subscription.tenant;
      const plan = subscription.subscriptionPlan;
      const expirationDate = subscription.trialEnd || subscription.currentPeriodEnd;
      
      // Créer l'alerte ORION via OrionAlertsService
      if (this.orionAlertsService) {
        await this.orionAlertsService.saveAlert(subscription.tenantId, {
          alertType: 'FINANCIAL',
          severity: 'WARNING',
          title: 'Risque de Non-Renouvellement',
          description: `Le tenant ${tenant?.name || subscription.tenantId} n'a pas répondu au rappel J-1. Risque de non-renouvellement de l'abonnement.`,
          recommendation: `Contacter le promoteur pour comprendre les raisons du non-renouvellement et proposer une solution adaptée.`,
          message: `Risque de non-renouvellement - ${tenant?.name || subscription.tenantId}`,
          metadata: {
            ORION_FLAG: 'RISK_NON_RENEWAL',
            subscriptionId: subscription.id,
            tenantId: subscription.tenantId,
            tenantName: tenant?.name,
            planName: plan?.name,
            reason,
            trialEnd: subscription.trialEnd?.toISOString(),
            currentPeriodEnd: subscription.currentPeriodEnd?.toISOString(),
            expirationDate: expirationDate?.toISOString(),
            status: subscription.status,
            reminderType: 'J-1',
            timestamp: new Date().toISOString(),
          },
        });

        this.logger.warn(
          `📡 ORION: RISK_NON_RENEWAL alert created - Tenant: ${subscription.tenantId} - Subscription: ${subscription.id} - Reason: ${reason}`
        );
      } else {
        // Fallback si OrionAlertsService n'est pas disponible
        this.logger.warn(
          `📡 ORION: RISK_NON_RENEWAL - Tenant: ${subscription.tenantId} - Subscription: ${subscription.id} - Reason: ${reason} (OrionAlertsService not available)`
        );
      }
    } catch (error) {
      // Ne pas bloquer si ORION échoue
      this.logger.error('Failed to emit ORION risk alert:', error);
      
      // Log de secours pour audit
      this.logger.warn(
        `⚠️  ORION RISK_NON_RENEWAL (fallback log) - Tenant: ${subscription.tenantId} - Subscription: ${subscription.id} - Reason: ${reason}`
      );
    }
  }

  /**
   * Envoie un rappel pour une souscription
   * 
   * @returns true si envoyé avec succès, false sinon
   */
  private async sendReminder(
    subscription: any,
    daysRemaining: number,
    reminderType: 'J-7' | 'J-3' | 'J-1',
  ): Promise<boolean> {
    // 1. Vérifier si le rappel a déjà été envoyé (prévention doublons)
    const existingReminder = await this.prisma.billingReminderLog.findUnique({
      where: {
        subscriptionId_reminderType_daysRemaining: {
          subscriptionId: subscription.id,
          reminderType,
          daysRemaining,
        },
      },
    });

    if (existingReminder) {
      this.logger.debug(
        `⏭️  Reminder ${reminderType} already sent for subscription ${subscription.id} - Skipping`
      );
      return true; // Déjà envoyé, considéré comme succès
    }

    const tenant = subscription.tenant;

    // ⭐ ALIGNEMENT NOUVEAUX PLANS — le nom du plan vient désormais de
    //    `pricing_plans` (source de vérité : « Helm Essentiel », « Helm
    //    Croissance », « Helm Performance », « Helm Institution »).
    //    ⚠️ L'ancienne relation `subscriptionPlan` (table obsolète
    //    subscription_plans) affichait des plans disparus (« Plan Mensuel -
    //    1 École ») et le champ `plan` contient le code brut (LEAD/GROW…).
    const planDisplay = await this.pricingService
      .resolvePlanDisplay(String(subscription.plan || ''))
      .catch(() => null);
    const plansGrid = await this.pricingService
      .getActivePlansGrid()
      .catch(() => [] as Awaited<ReturnType<PricingService['getActivePlansGrid']>>);
    const bilingualYearlyFee = subscription.bilingualEnabled
      ? await this.pricingService.getBilingualYearlyFee().catch(() => null)
      : null;

    const planName = planDisplay?.name || 'Plan';
    const planCode = planDisplay?.code || String(subscription.plan || '');
    const planRange = planDisplay
      ? planDisplay.studentMax == null
        ? `${planDisplay.studentMin} élèves et plus`
        : `${planDisplay.studentMin} à ${planDisplay.studentMax} élèves`
      : null;
    const planAnnualFee = planDisplay?.yearlyAmount ?? null;
    const planActivationFee = planDisplay?.initialFee ?? null;
    const renewalFee =
      planAnnualFee != null
        ? planAnnualFee + (bilingualYearlyFee ?? 0)
        : null;

    // Téléphone de contact établissement (User n'a pas de champ phone dans le schéma)
    const schoolSettings = await this.prisma.schoolSettings.findUnique({
      where: { tenantId: subscription.tenantId },
      select: { phone: true },
    });
    const contactPhone = schoolSettings?.phone ?? null;

    // 2. Récupérer le promoteur (user avec role PROMOTER)
    const promoter = await this.prisma.user.findFirst({
      where: {
        tenantId: subscription.tenantId,
        role: 'PROMOTER',
        status: 'active',
      },
    });

    if (!promoter) {
      this.logger.warn(
        `⚠️  No promoter found for tenant ${subscription.tenantId} - Skipping reminder`
      );
      
      // Enregistrer l'échec dans le log
      await this.prisma.billingReminderLog.create({
        data: {
          tenantId: subscription.tenantId,
          subscriptionId: subscription.id,
          reminderType,
          daysRemaining,
          success: false,
          errorMessage: 'No promoter found',
          channels: {},
        },
      });
      
      return false;
    }

    // 3. Paramètres communication tenant (table settings_communication)
    const sc = tenant.settingsCommunication;
    const smsEnabled = sc?.smsEnabled !== false;
    const emailEnabled = sc?.emailEnabled !== false;
    const whatsappEnabled = sc?.whatsappEnabled !== false;

    // ⭐ Lien de renouvellement : page Facturation réelle (Paramètres →
    //    Facturation) — l'ancien chemin /billing/renew n'existait pas (404).
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || 'https://app.academiahelm.com').trim().replace(/\/$/, '');
    const renewalUrl = `${frontendUrl}/app/settings/billing`;

    // ⭐ Message SMS/WhatsApp aligné nouveaux plans (nom lisible + frais annuels)
    const message = this.buildReminderMessage(
      tenant.name,
      planName,
      planRange,
      renewalFee,
      daysRemaining,
      subscription.status,
      renewalUrl,
    );

    // 4. Envoyer via tous les canaux disponibles
    const results = {
      sms: false,
      email: false,
      whatsapp: false,
    };

    const errors: string[] = [];

    // 4.1. SMS
    if (smsEnabled && contactPhone) {
      try {
        await this.smsService.sendSms({
          to: contactPhone,
          message: message,
        });
        results.sms = true;
        this.logger.log(`✅ SMS reminder sent to ${contactPhone}`);
      } catch (error: any) {
        errors.push(`SMS: ${error.message}`);
        this.logger.error(`Failed to send SMS reminder to ${contactPhone}:`, error);
      }
    }

    // 4.2. Email
    if (emailEnabled && promoter.email) {
      try {
        const emailContent = this.emailService.formatBillingReminderEmail({
          schoolName: tenant.name,
          planName,
          planCode,
          planRange,
          planAnnualFee,
          planActivationFee,
          bilingualEnabled: !!subscription.bilingualEnabled,
          bilingualYearlyFee,
          renewalFee,
          daysRemaining,
          status: subscription.status,
          renewalUrl,
          plansGrid,
        });

        await this.emailService.sendCategorized({
          tenantId: subscription.tenantId,
          category: 'FINANCE',
          subCategory: 'rappel_renouvellement_abonnement',
          module: 'billing',
          to: promoter.email,
          toName: `${promoter.firstName || ''} ${promoter.lastName || ''}`.trim() || undefined,
          subject: emailContent.subject,
          html: emailContent.html,
          text: emailContent.text,
          recipientType: 'STAFF',
          recipientId: promoter.id,
          triggeredBy: 'AUTOMATION',
          // ⭐ 2026-12-02 (batch 207) — notification PLATEFORME → école
          // tenante : Resend, pas le SMTP de l'école.
          platformOrigin: true,
          relatedEntityId: subscription.id,
          relatedEntityType: 'Subscription',
        });
        results.email = true;
        this.logger.log(`✅ Email reminder sent to ${promoter.email}`);
      } catch (error: any) {
        errors.push(`Email: ${error.message}`);
        this.logger.error(`Failed to send email reminder to ${promoter.email}:`, error);
      }
    }

    // 4.3. WhatsApp
    if (whatsappEnabled && contactPhone) {
      try {
        const whatsappMessage = this.whatsappService.formatBillingReminderMessage({
          schoolName: tenant.name,
          planName: `${planName}${planRange ? ` (${planRange})` : ''}${renewalFee != null ? ` — frais annuels ${renewalFee.toLocaleString('fr-FR').replace(/\u202f|\u00a0/g, ' ')} FCFA` : ''}`,
          daysRemaining,
          status: subscription.status,
          renewalUrl,
        });

        await this.whatsappService.sendWhatsApp({
          to: contactPhone,
          message: whatsappMessage,
        });
        results.whatsapp = true;
        this.logger.log(`✅ WhatsApp reminder sent to ${contactPhone}`);
      } catch (error: any) {
        errors.push(`WhatsApp: ${error.message}`);
        this.logger.error(`Failed to send WhatsApp reminder to ${contactPhone}:`, error);
      }
    }

    // 5. Enregistrer dans BillingReminderLog
    const success = results.sms || results.email || results.whatsapp;
    
    await this.prisma.billingReminderLog.create({
      data: {
        tenantId: subscription.tenantId,
        subscriptionId: subscription.id,
        reminderType,
        daysRemaining,
        channels: results,
        success,
        errorMessage: errors.length > 0 ? errors.join('; ') : null,
        metadata: {
          promoterId: promoter.id,
          promoterEmail: promoter.email,
          contactPhone,
          communicationSettings: {
            smsEnabled,
            emailEnabled,
            whatsappEnabled,
          },
        },
      },
    });

    if (success) {
      this.logger.log(
        `📧 Reminders sent to ${promoter.email} for tenant ${tenant.name} - ${daysRemaining} days remaining (SMS: ${results.sms}, Email: ${results.email}, WhatsApp: ${results.whatsapp})`
      );
    } else {
      this.logger.error(
        `❌ Failed to send any reminder for tenant ${tenant.name} - Errors: ${errors.join('; ')}`
      );
    }

    return success;
  }

  /**
   * Construit le message de rappel (SMS/WhatsApp court)
   * ⭐ Aligné nouveaux plans : nom OFFICIEL du plan + frais annuels à régler.
   */
  private buildReminderMessage(
    schoolName: string,
    planName: string,
    planRange: string | null,
    renewalFee: number | null,
    daysRemaining: number,
    status: string,
    renewalUrl: string,
  ): string {
    const statusText = status === 'TRIAL_ACTIVE' ? 'période d\'essai' : 'abonnement';
    const feeText = renewalFee != null
      ? `Frais annuels à régler : ${renewalFee.toLocaleString('fr-FR').replace(/\u202f|\u00a0/g, ' ')} FCFA.`
      : '';

    return `
Bonjour,

Votre ${statusText} pour ${schoolName} expire dans ${daysRemaining} jour${daysRemaining > 1 ? 's' : ''}.

Plan : ${planName}${planRange ? ` (${planRange})` : ''}
${feeText}

Au renouvellement, seuls les frais annuels sont dus (activation déjà réglée à la signature).

Pour renouveler :
${renewalUrl}

Cordialement,
L'équipe Academia Helm
    `.trim();
  }

  /**
   * Méthode manuelle pour forcer l'envoi d'un rappel (super admin)
   */
  async sendManualReminder(
    subscriptionId: string,
    reminderType: 'J-7' | 'J-3' | 'J-1',
  ) {
    const subscription = await this.prisma.subscription.findUnique({
      where: { id: subscriptionId },
      include: {
        tenant: {
          include: {
            settingsCommunication: true,
          },
        },
        subscriptionPlan: true,
      },
    });

    if (!subscription) {
      throw new Error(`Subscription not found: ${subscriptionId}`);
    }

    const expirationDate = subscription.trialEnd || subscription.currentPeriodEnd;
    if (!expirationDate) {
      throw new Error('No expiration date found for subscription');
    }

    const now = new Date();
    const daysRemaining = Math.ceil(
      (expirationDate.getTime() - now.getTime()) / (1000 * 60 * 60 * 24)
    );

    return this.sendReminder(subscription, daysRemaining, reminderType);
  }
}
