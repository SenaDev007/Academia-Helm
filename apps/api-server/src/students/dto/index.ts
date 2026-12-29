// Re-export existing
export * from './create-student.dto';
export * from './update-student.dto';
export * from './create-admission.dto';
export * from './update-admission.dto';
export * from './update-card-design.dto';

// New DTOs for Prisma controller endpoints
import { IsString, IsOptional, IsDateString, IsIn, IsUUID, IsBoolean, IsArray, ArrayMinSize, ArrayMaxSize, ValidateNested } from 'class-validator';
import { Type } from 'class-transformer';

export class CreateStudentPrismaDto {
  @IsString() firstName: string;
  @IsString() lastName: string;
  @IsUUID() academicYearId: string;
  @IsUUID() schoolLevelId: string;
  @IsOptional() @IsDateString() dateOfBirth?: string;
  @IsOptional() @IsIn(['M', 'F']) gender?: string;
  @IsOptional() @IsString() nationality?: string;
  @IsOptional() @IsString() primaryLanguage?: string;
  @IsOptional() @IsString() npi?: string;
  @IsOptional() @IsString() photoUrl?: string;
  @IsOptional() @IsString() placeOfBirth?: string;
  /** Frontend may send tenantId — ignored (resolved server-side) */
  @IsOptional() @IsString() tenantId?: string;
}

export class UpdateStudentPrismaDto {
  @IsOptional() @IsString() firstName?: string;
  @IsOptional() @IsString() lastName?: string;
  @IsOptional() @IsDateString() dateOfBirth?: string;
  @IsOptional() @IsIn(['M', 'F']) gender?: string;
  @IsOptional() @IsString() nationality?: string;
  @IsOptional() @IsString() primaryLanguage?: string;
  @IsOptional() @IsString() npi?: string;
  @IsOptional() @IsString() photoUrl?: string;
  @IsOptional() @IsString() placeOfBirth?: string;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsIn(['ACTIVE', 'INACTIVE', 'GRADUATED', 'TRANSFERRED', 'ARCHIVED']) status?: string;
  /** Année académique — tout enregistrement élève DOIT être lié à une année
   *  (conformément au pattern RH/finance du projet). Permet la réinscription
   *  et le transfert inter-années via PUT /students/:id. */
  @IsOptional() @IsUUID() academicYearId?: string;
  /** Niveau scolaire — obligatoire pour le scoped multi-niveaux (pattern RH). */
  @IsOptional() @IsUUID() schoolLevelId?: string;
  /** Année académique courante (pour réinscription sans perdre l'année d'origine). */
  @IsOptional() @IsUUID() currentAcademicYearId?: string;
  /** Frontend may send tenantId — ignored */
  @IsOptional() @IsString() tenantId?: string;

  /** ⭐ 2026-12-29 — Aptitude sportive ('APTE'|'INAPTE') — étape « Santé & Sport »
   *  de l'inscription. Un élève INAPTE ne sera pas noté en EPS. */
  @IsOptional() @IsIn(['APTE', 'INAPTE']) sportAptitude?: string;
  /** Motif d'inaptitude (certificat médical…) — purgé au retour à APTE sans nouveau motif. */
  @IsOptional() @IsString() sportAptitudeComment?: string;
}

/** ⭐ 2026-12-29 — Données médicales de l'élève (étape « Santé & Sport » ;
 *  serviront au futur module infirmerie). Stockées dans MedicalRecord. */
export class StudentMedicalDataDto {
  @IsOptional() @IsString() bloodType?: string;
  @IsOptional() @IsArray() @IsString({ each: true }) allergies?: string[];
  @IsOptional() @IsArray() @IsString({ each: true }) chronicConditions?: string[];
  @IsOptional() @IsArray() @IsString({ each: true }) medications?: string[];
  @IsOptional() @IsString() emergencyContactName?: string;
  @IsOptional() @IsString() emergencyContactPhone?: string;
  @IsOptional() @IsString() notes?: string;
}

/** PUT /students/:id/medical — mise à jour partielle (tout est optionnel). */
export class UpdateStudentMedicalDto {
  @IsOptional() @IsIn(['APTE', 'INAPTE']) sportAptitude?: string;
  @IsOptional() @IsString() sportAptitudeComment?: string;
  @IsOptional() @ValidateNested() @Type(() => StudentMedicalDataDto)
  medical?: StudentMedicalDataDto;
}

export class EnrollStudentDto {
  @IsUUID() academicYearId: string;
  @IsUUID() schoolLevelId: string;
  @IsUUID() classId: string;
  @IsIn(['NEW', 'REPEAT', 'PROMOTION', 'TRANSFER']) enrollmentType: string;
  @IsDateString() enrollmentDate: string;
  /** Frontend may send tenantId — ignored (resolved server-side) */
  @IsOptional() @IsString() tenantId?: string;
}

/**
 * ⭐ Bascule "Nouvel élève / Ancien élève" pour un StudentEnrollment existant.
 *
 * Règle métier :
 *   - 'NEW' → l'élève paie les frais d'INSCRIPTION (exclut REINSCRIPTION)
 *   - 'REPEAT' (ou PROMOTION/TRANSFER) → l'élève paie les frais de
 *     REINSCRIPTION (exclut INSCRIPTION). S'il n'y a pas de frais de
 *     réinscription configurés, il ne paie que la scolarité.
 *
 * Effet de bord : après mise à jour, le StudentAccount de l'élève pour
 * l'année courante est recalculé (breakdowns + totalDue) pour refléter
 * le nouveau type d'enrollment.
 */
export class UpdateEnrollmentTypeDto {
  @IsIn(['NEW', 'REPEAT', 'PROMOTION', 'TRANSFER']) enrollmentType: string;
  @IsUUID() academicYearId: string;
}

export class ArchiveStudentDto {
  @IsOptional() @IsString() reason?: string;
}

export class CreateGuardianDto {
  @IsString() firstName: string;
  @IsString() lastName: string;
  @IsOptional() @IsString() phone?: string;
  @IsOptional() @IsString() email?: string;
  @IsString() relationship: string;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsBoolean() isPrimary?: boolean;
  /**
   * ⭐ (demande promoteur, nov. 2026) Créer le compte parent (User role=PARENT)
   * en même temps que l'ajout du responsable — défaut true (comportement
   * 2026-09-19). false = étape skippée : le compte sera créable plus tard
   * depuis l'onglet Famille → sous-onglet « Création de compte »
   * (POST /students/:studentId/guardians/:guardianId/account).
   */
  @IsOptional() @IsBoolean() createAccount?: boolean;
  /**
   * ⭐ (demande promoteur, nov. 2026) Envoyer les informations de connexion
   * au parent par email + Helm Connect (pattern « modal d'encaissement ») —
   * défaut false. N'a d'effet que si un compte est créé (createAccount !== false).
   */
  @IsOptional() @IsBoolean() sendCredentials?: boolean;
  /** Frontend may send tenantId — ignored */
  @IsOptional() @IsString() tenantId?: string;
}

export class UpdateGuardianDto {
  @IsOptional() @IsString() firstName?: string;
  @IsOptional() @IsString() lastName?: string;
  @IsOptional() @IsString() phone?: string;
  @IsOptional() @IsString() email?: string;
  @IsOptional() @IsString() address?: string;
  @IsOptional() @IsString() tenantId?: string;
}

export class UpdateGuardianRelationDto {
  @IsOptional() @IsString() relationship?: string;
  @IsOptional() @IsBoolean() isPrimary?: boolean;
  @IsOptional() @IsString() tenantId?: string;
}

/**
 * ⭐ (demande promoteur, nov. 2026) Création du compte parent en même temps
 * que l'inscription de l'élève (wizard Onglet Inscriptions) :
 *   - createAccount=false  → NE PAS créer le User parent (étape skippée —
 *     rattrapable dans l'onglet Famille → sous-onglet « Création de compte »)
 *   - sendCredentials=true → envoyer les informations de connexion au parent
 *     par email + Helm Connect (pattern « modal d'encaissement » du module
 *     Finance — receipt-notification-finance.service.ts).
 * Défauts rétro-compatibles : compte créé (comportement 2026-09-19),
 * identifiants NON envoyés (l'envoi est explicite).
 */
export class ProvisionParentAccountDto {
  /** Créer (ou garantir) le User parent — défaut true. */
  @IsOptional() @IsBoolean() createAccount?: boolean;
  /** Envoyer les identifiants de connexion au parent — défaut true. */
  @IsOptional() @IsBoolean() sendCredentials?: boolean;
  /**
   * Canaux d'envoi — défaut ['sms', 'email'] (⭐ 16/11/2026 fix 1.0.8 :
   * SMS via Termii en premier — le parent sans email ne peut pas recevoir
   * l'email ; Helm Connect retiré des identifiants : le message chat suppose
   * déjà un compte connecté ; WhatsApp conservé pour compat).
   */
  @IsOptional()
  @IsArray()
  @IsIn(['email', 'whatsapp', 'sms', 'helm_connect'], { each: true })
  channels?: ('email' | 'whatsapp' | 'sms' | 'helm_connect')[];
  /** Frontend may send tenantId — ignored */
  @IsOptional() @IsString() tenantId?: string;
}

/**
 * ⭐ (demande promoteur, nov. 2026 — « une vingtaine de parents sans compte,
 * il faut pouvoir tout faire d'un coup ») GÉNÉRATION MULTIPLE des comptes
 * parents (sous-onglet « Création de compte ») :
 *   - action='create' → crée les comptes des responsables SANS compte +
 *     envoi des identifiants (SMS + email + Helm Connect)
 *   - action='resend' → renvoie les identifiants (mot de passe régénéré)
 *     aux responsables AVEC compte
 * Endpoint : POST /students/guardians/account/bulk
 */
export class BulkProvisionParentAccountDto {
  /** Identifiants des responsables (guardians) à traiter. */
  @IsArray()
  @IsString({ each: true })
  guardianIds: string[];

  /**
   * 'create' (défaut) = création multiple des comptes manquants ;
   * 'resend' = envoi multiple des identifiants des comptes existants.
   */
  @IsOptional()
  @IsIn(['create', 'resend'])
  action?: 'create' | 'resend';

  /**
   * ⭐ déc. 2026 (demande promoteur) — canaux d'envoi explicites :
   * ['whatsapp'] = « Envoi groupé par API Cloud WhatsApp » pour les parents
   * sans identifiant ; défaut = WhatsApp Business + email de l'école.
   */
  @IsOptional()
  @IsArray()
  @IsIn(['email', 'whatsapp', 'sms', 'helm_connect'], { each: true })
  channels?: ('email' | 'whatsapp' | 'sms' | 'helm_connect')[];

  /** Frontend may send tenantId — ignored */
  @IsOptional() @IsString() tenantId?: string;
}

export class RecordAttendanceDto {
  @IsUUID() studentId: string;
  @IsUUID() academicYearId: string;
  @IsDateString() date: string;
  @IsOptional() @IsIn(['PRESENT', 'ABSENT', 'LATE', 'EXCUSED']) status?: string;
  @IsOptional() @IsString() notes?: string;
  @IsOptional() @IsUUID() classId?: string;
  /** Frontend may send tenantId — ignored */
  @IsOptional() @IsString() tenantId?: string;
}

export class RecordClassAttendanceDto {
  @IsUUID() classId: string;
  @IsUUID() academicYearId: string;
  @IsDateString() date: string;
  @IsOptional() @IsIn(['PRESENT', 'ABSENT', 'LATE', 'EXCUSED']) defaultStatus?: string;
  @IsOptional() @IsString() tenantId?: string;
}

export class CreateDisciplineDto {
  @IsUUID() studentId: string;
  @IsUUID() academicYearId: string;
  @IsString() type: string;
  @IsString() reason: string;
  @IsOptional() @IsDateString() actionDate?: string;
  @IsOptional() @IsString() sanction?: string;
  @IsOptional() @IsString() notes?: string;
  @IsOptional() @IsString() tenantId?: string;
}

export class UpdateDisciplineDto {
  @IsOptional() @IsString() type?: string;
  @IsOptional() @IsString() reason?: string;
  @IsOptional() @IsDateString() actionDate?: string;
  @IsOptional() @IsString() sanction?: string;
  @IsOptional() @IsString() notes?: string;
  @IsOptional() @IsString() tenantId?: string;
}

export class CreateStudentDocumentDto {
  @IsString() documentType: string;
  @IsString() fileName: string;
  @IsString() filePath: string;
  @IsOptional() @IsString() mimeType?: string;
  // ⭐ Requis par documents-prisma.service.ts:createStudentDocument — sans ça,
  //    le service lève une erreur car academicYearId/schoolLevelId sont undefined.
  @IsOptional() @IsString() academicYearId?: string;
  @IsOptional() @IsString() schoolLevelId?: string;
  @IsOptional() @IsString() tenantId?: string;
  @IsOptional() @IsString() uploadedBy?: string;
}

export class CreateTransferRequestDto {
  @IsUUID() studentId: string;
  @IsUUID() academicYearId: string;
  @IsUUID() fromClassId: string;
  @IsUUID() toClassId: string;
  @IsOptional() @IsString() reason?: string;
  @IsOptional() @IsString() tenantId?: string;
}

export class DecideAdmissionDto {
  @IsIn(['ACCEPTED', 'REJECTED']) decision: string;
  @IsOptional() @IsString() comment?: string;
}

// ============================================================================
// ⭐ BULK ACTIONS — Actions multiples sur un groupe d'élèves
// ============================================================================

/**
 * Changement de statut en masse.
 * Statuts autorisés (cohérents avec StudentStatus Prisma) :
 *   ACTIVE, INACTIVE, GRADUATED, TRANSFERRED, ARCHIVED, WITHDRAWN, SUSPENDED
 */
export class BulkStatusUpdateDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @IsUUID('4', { each: true })
  studentIds: string[];

  @IsIn(['ACTIVE', 'INACTIVE', 'GRADUATED', 'TRANSFERRED', 'ARCHIVED', 'WITHDRAWN', 'SUSPENDED'])
  status: string;

  @IsOptional() @IsString() reason?: string;

  /** Frontend may send tenantId — ignored (resolved server-side) */
  @IsOptional() @IsString() tenantId?: string;
}

/**
 * Archivage en masse (pas de suppression physique — conforme au pattern RH).
 * Écrit un audit log par élève avec la raison fournie.
 */
export class BulkArchiveDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @IsUUID('4', { each: true })
  studentIds: string[];

  @IsOptional() @IsString() reason?: string;

  @IsOptional() @IsString() tenantId?: string;
}

/**
 * Réinscription en masse pour une nouvelle année académique.
 *
 * - Crée un StudentEnrollment par élève (status VALIDATED)
 * - Met à jour currentAcademicYearId + status ACTIVE
 * - Si classId fourni → affecte tous les élèves à cette classe
 * - Si enrollmentType 'REPEAT' ou 'PROMOTION' → l'élève paiera les frais de
 *   réinscription (exclut INSCRIPTION). Si 'NEW' → frais d'inscription complets.
 */
export class BulkReenrollDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @IsUUID('4', { each: true })
  studentIds: string[];

  @IsUUID() academicYearId: string;

  @IsUUID() schoolLevelId: string;

  /** Optionnel : si fourni, tous les élèves sont affectés à cette classe.
   *  Sinon, les élèves sont réinscrits sans affectation de classe. */
  @IsOptional() @IsUUID() classId?: string;

  @IsIn(['NEW', 'REPEAT', 'PROMOTION', 'TRANSFER']) enrollmentType: string;

  @IsOptional() @IsString() tenantId?: string;
}
