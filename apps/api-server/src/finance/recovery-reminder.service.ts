/**
 * SOUS-MODULE 4 — Recouvrement intelligent (RecoveryReminder)
 * Détection retards, niveaux WARNING (J+3), URGENT (J+7), FINAL_NOTICE (J+15), anti-harcèlement.
 * Blocage automatique si balance > RECOVERY_BLOCK_THRESHOLD (paramètre env).
 */
import { Injectable, Logger, NotFoundException, Optional } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../database/prisma.service';
import { scheduleBootCatchup } from '../common/boot-catchup';
import { ReminderLevel, ReminderChannel } from '@prisma/client';
import { RecoveryReminderEmailService } from './recovery-reminder-email.service';

@Injectable()
export class RecoveryReminderService {
  private readonly logger = new Logger(RecoveryReminderService.name);
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    @Optional() private readonly recoveryEmailService?: RecoveryReminderEmailService,
  ) {}

  /**
   * ⭐ AUDIT SOMMEIL STRICT §8 (2026-12-20) — ex-@Cron('0 2 * * *') : rattrapage
   *    au BOOT uniquement (conteneur réveillé par un utilisateur/déploiement).
   *    Détection idempotente : les niveaux de relance (WARNING → URGENT →
   *    FINAL_NOTICE) sont créés une seule fois (anti-harcèlement natif).
   */
  onApplicationBootstrap(): void {
    scheduleBootCatchup(this.logger, 'RecoveryReminderDetection', 20_000, () =>
      this.runNightlyDetection(),
    );
  }

  /**
   * Détecte les comptes en retard et crée les relances selon le niveau (J+3, J+7, J+15).
   *
   * FIX OOM: Process tenants in batches of 5, with forced GC between batches.
   * Previously loaded ALL tenants × ALL accounts in one go → OOM crash at ~2AM.
   */
  async runNightlyDetection() {
    const BATCH_SIZE = 5;
    let skip = 0;
    let totalProcessed = 0;

    while (true) {
      const tenants = await this.prisma.tenant.findMany({
        where: { status: 'active' },
        select: { id: true },
        take: BATCH_SIZE,
        skip,
      });

      if (tenants.length === 0) break;

      for (const t of tenants) {
        try {
          await this.processTenantReminders(t.id);
          totalProcessed++;
        } catch (e) {
          console.error(`RecoveryReminder nightly failed for tenant ${t.id}:`, e);
        }
      }

      skip += BATCH_SIZE;

      // Allow GC between batches to prevent heap growth
      if (global.gc) global.gc();
    }

    console.log(`RecoveryReminder nightly: processed ${totalProcessed} tenants`);
  }

  async processTenantReminders(tenantId: string) {
    const ACCOUNT_BATCH_SIZE = 200;
    let accountSkip = 0;
    let totalProcessed = 0;
    const created: any[] = [];

    while (true) {
      const accounts = await this.prisma.studentAccount.findMany({
        where: {
          tenantId,
          balance: { gt: 0 },
          isBlocked: false,
        },
        include: {
          student: { select: { id: true, firstName: true, lastName: true } },
          recoveryReminders: { orderBy: { sentAt: 'desc' }, take: 5 },
        },
        take: ACCOUNT_BATCH_SIZE,
        skip: accountSkip,
      });

      if (accounts.length === 0) break;

      const now = new Date();

      // ⭐ BRIEF PERF 3.4 — N+1 éliminé : les années académiques du batch
      // sont résolues en UNE requête (IN) puis mises en cache dans une Map.
      // Avant : academicYear.findFirst PAR compte dans la boucle (200 requêtes
      // par batch de 200 comptes — alors que le tenant n'a que quelques années).
      const yearIds = [...new Set(accounts.map((a) => a.academicYearId).filter(Boolean))];
      const yearsById = new Map<string, Date | null>();
      if (yearIds.length > 0) {
        const years = await this.prisma.academicYear.findMany({
          where: { id: { in: yearIds } },
          select: { id: true, startDate: true },
        });
        for (const y of years) yearsById.set(y.id, y.startDate ? new Date(y.startDate) : null);
      }

      for (const account of accounts) {
        const balance = Number(account.balance);
        if (balance <= 0) continue;

        const reminders = account.recoveryReminders;
        const lastWarning = reminders.find((r) => r.reminderLevel === ReminderLevel.WARNING);
        const lastUrgent = reminders.find((r) => r.reminderLevel === ReminderLevel.URGENT);
        const lastFinal = reminders.find((r) => r.reminderLevel === ReminderLevel.FINAL_NOTICE);

        const refDate = yearsById.get(account.academicYearId) ?? account.createdAt;
        const daysSinceStart = Math.floor((now.getTime() - refDate.getTime()) / (1000 * 60 * 60 * 24));

        if (daysSinceStart >= 15 && !lastFinal) {
          await this.createReminder(tenantId, account.id, account.academicYearId, ReminderLevel.FINAL_NOTICE, balance);
          created.push({ accountId: account.id, level: ReminderLevel.FINAL_NOTICE });
        } else if (daysSinceStart >= 7 && !lastUrgent) {
          await this.createReminder(tenantId, account.id, account.academicYearId, ReminderLevel.URGENT, balance);
          created.push({ accountId: account.id, level: ReminderLevel.URGENT });
        } else if (daysSinceStart >= 3 && !lastWarning) {
          await this.createReminder(tenantId, account.id, account.academicYearId, ReminderLevel.WARNING, balance);
          created.push({ accountId: account.id, level: ReminderLevel.WARNING });
        }

        // Blocage automatique si balance > seuil (RECOVERY_BLOCK_THRESHOLD en unités monétaires, ex. 50000)
        const blockThreshold = this.config.get<number>('RECOVERY_BLOCK_THRESHOLD', { infer: true })
          ?? Number(process.env.RECOVERY_BLOCK_THRESHOLD);
        if (typeof blockThreshold === 'number' && blockThreshold > 0 && balance >= blockThreshold) {
          await this.prisma.studentAccount.update({
            where: { id: account.id },
            data: { isBlocked: true, status: 'BLOCKED' as const, updatedAt: new Date() },
          });
        }

        totalProcessed++;
      }

      accountSkip += ACCOUNT_BATCH_SIZE;

      // Allow GC between account batches
      if (global.gc) global.gc();
    }

    return { processed: totalProcessed, created };
  }

  async createReminder(
    tenantId: string,
    studentAccountId: string,
    academicYearId: string,
    reminderLevel: ReminderLevel,
    amountDue: number,
    sentVia: ReminderChannel = ReminderChannel.SMS,
  ) {
    const reminder = await this.prisma.recoveryReminder.create({
      data: {
        tenantId,
        academicYearId,
        studentAccountId,
        reminderLevel,
        amountDue,
        sentVia,
        sentAt: new Date(),
        createdBySystem: true,
      },
      include: { studentAccount: { include: { student: true } } },
    });

    // ⚠️ Envoi effectif de l'email au parent (Guardian) — avant cette ligne,
    // le reminder était seulement créé en DB mais AUCUN email n'était envoyé.
    // On fait l'envoi en fire-and-forget (non bloquant) pour ne pas ralentir
    // le cron nightly, et on logge le résultat.
    // @Optional() — si le service n'est pas disponible (ex: CommunicationModule
    // non importé), on skip sans crasher.
    if (this.recoveryEmailService && (sentVia === ReminderChannel.EMAIL || sentVia === ReminderChannel.SMS)) {
      // On essaie l'email même si sentVia=SMS car l'email est plus fiable que
      // le SMS (pas de coût, pas de numéro à vérifier).
      this.recoveryEmailService
        .sendRecoveryEmailToParent(tenantId, studentAccountId, reminderLevel, amountDue)
        .then((sent) => {
          if (sent) {
            console.log(
              `[RecoveryReminder] Email envoyé au parent pour ${reminder.studentAccount?.student?.firstName} ${reminder.studentAccount?.student?.lastName} — level=${reminderLevel}, amount=${amountDue}`,
            );
          }
        })
        .catch((err) => {
          console.error(
            `[RecoveryReminder] Failed to send email for account ${studentAccountId}:`,
            err.message,
          );
        });
    }

    return reminder;
  }

  async sendManualReminder(
    tenantId: string,
    studentAccountId: string,
    level: ReminderLevel | string,
    channel: ReminderChannel | string,
  ) {
    const account = await this.prisma.studentAccount.findFirst({
      where: { id: studentAccountId, tenantId },
    });
    if (!account) throw new NotFoundException('StudentAccount not found');
    const lvl = Object.values(ReminderLevel).includes(level as ReminderLevel) ? (level as ReminderLevel) : ReminderLevel.WARNING;
    const ch = Object.values(ReminderChannel).includes(channel as ReminderChannel) ? (channel as ReminderChannel) : ReminderChannel.SMS;
    return this.createReminder(tenantId, studentAccountId, account.academicYearId, lvl, Number(account.balance), ch);
  }

  async findAll(
    tenantId: string,
    filters: {
      academicYearId?: string;
      studentAccountId?: string;
      reminderLevel?: string;
    },
  ) {
    const where: any = { tenantId };
    if (filters.academicYearId) where.academicYearId = filters.academicYearId;
    if (filters.studentAccountId) where.studentAccountId = filters.studentAccountId;
    if (filters.reminderLevel) where.reminderLevel = filters.reminderLevel;

    return this.prisma.recoveryReminder.findMany({
      where,
      include: { studentAccount: { include: { student: { select: { id: true, firstName: true, lastName: true } } } } },
      orderBy: { sentAt: 'desc' },
      take: 200,
    });
  }

  /**
   * Supprime une relance (pour correction d'erreurs de saisie).
   */
  async deleteReminder(tenantId: string, reminderId: string) {
    const reminder = await this.prisma.recoveryReminder.findFirst({
      where: { id: reminderId, tenantId },
    });
    if (!reminder) {
      throw new NotFoundException('Relance introuvable');
    }
    await this.prisma.recoveryReminder.delete({ where: { id: reminderId } });
    return { success: true, deleted: true };
  }
}
