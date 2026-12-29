'use client';

import { useState, useEffect } from 'react';
import { User, MapPin, GraduationCap, Users, Shield, BookOpen, School, Save, Loader2, HeartPulse } from 'lucide-react';
import { useModuleContext } from '@/hooks/useModuleContext';
import PhoneInput from '@/components/ui/phone-input';

interface AdmissionFormProps {
  initialData?: any;
  onSubmit: (data: any) => Promise<void>;
}

// ⭐ 2026-12-29 — SANTÉ & SPORT : groupes sanguins disponibles + conversion
// « une valeur par ligne » → array (allergies / maladies chroniques / traitements).
const BLOOD_TYPES = ['O+', 'O-', 'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-'];
const splitLines = (v: string): string[] =>
  String(v || '').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);

export default function AdmissionForm({ initialData, onSubmit }: AdmissionFormProps) {
  const { academicYear, schoolLevel, tenantId } = useModuleContext();
  const [levels, setLevels] = useState<any[]>([]);
  const [classes, setClasses] = useState<any[]>([]);
  const [series, setSeries] = useState<any[]>([]);
  const [isLoadingLevels, setIsLoadingLevels] = useState(false);
  const [isLoadingClasses, setIsLoadingClasses] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);

  const [formData, setFormData] = useState({
    academicYearId: academicYear?.id || '',
    firstName: initialData?.firstName || '',
    lastName: initialData?.lastName || '',
    gender: initialData?.gender || '',
    birthDate: initialData?.birthDate ? new Date(initialData.birthDate).toISOString().split('T')[0] : '',
    birthPlace: initialData?.birthPlace || '',
    nationality: initialData?.nationality || 'Béninoise',
    address: initialData?.address || '',
    // ⭐ FIX 2026-11-15 : jamais la sentinelle 'ALL' du sélecteur global en
    //    body (403 AccessScopeGuard pour les profils restreints).
    requestedLevelId: initialData?.requestedLevelId
      || (schoolLevel?.id && schoolLevel.id !== 'ALL' ? schoolLevel.id : ''),
    requestedClassId: initialData?.requestedClassId || '',
    requestedSeriesId: initialData?.requestedSeriesId || '',
    wantsBilingual: false, // Supprimé du formulaire — l'école est déjà bilingue ou non
    previousSchool: initialData?.previousSchool || '',
    previousLevel: initialData?.previousLevel || '',
    changeReason: initialData?.changeReason || '',
    // Statut élève : nouveau (INSCRIPTION) vs ancien (REINSCRIPTION)
    isNewStudent: initialData?.isNewStudent ?? true,
    mainGuardianName: initialData?.mainGuardianName || '',
    mainGuardianPhone: initialData?.mainGuardianPhone || '',
    mainGuardianEmail: initialData?.mainGuardianEmail || '',
    mainGuardianRelationship: initialData?.mainGuardianRelationship || 'PÈRE',
    mainGuardianAddress: initialData?.mainGuardianAddress || '',
    mainGuardianProfession: initialData?.mainGuardianProfession || '',
    // ⭐ 2026-12-29 — SANTÉ & SPORT : données médicales + aptitude sportive EPS
    bloodType: initialData?.bloodType || '',
    allergies: Array.isArray(initialData?.allergies) ? initialData.allergies.join('\n') : (initialData?.allergies || ''),
    chronicConditions: Array.isArray(initialData?.chronicConditions) ? initialData.chronicConditions.join('\n') : (initialData?.chronicConditions || ''),
    medications: Array.isArray(initialData?.medications) ? initialData.medications.join('\n') : (initialData?.medications || ''),
    emergencyContactName: initialData?.emergencyContactName || '',
    emergencyContactPhone: initialData?.emergencyContactPhone || '',
    medicalNotes: initialData?.medicalNotes || '',
    sportAptitude: initialData?.sportAptitude === 'INAPTE' ? 'INAPTE' : 'APTE',
    sportAptitudeComment: initialData?.sportAptitudeComment || '',
  });

  useEffect(() => {
    loadLevels();
  }, []);

  useEffect(() => {
    if (formData.requestedLevelId && levels.length > 0) {
      loadClasses(formData.requestedLevelId);
      loadSeries(formData.requestedLevelId);
    }
  }, [formData.requestedLevelId, levels]);

  const loadLevels = async () => {
    setIsLoadingLevels(true);
    try {
      // ⚠️ IMPORTANT : l'URL correcte est /api/school-levels (pas /api/settings/school-levels).
      // /api/school-levels récupère les niveaux depuis EducationStructureService
      // (Paramètres > Structure pédagogique) et les retourne au format
      // { id, code, label, isActive }.
      const res = await fetch('/api/school-levels', { credentials: 'include' });
      if (res.ok) {
        const data = await res.json();
        setLevels(Array.isArray(data) ? data : []);
      }
    } catch (e) {
      console.error('Failed to load school levels:', e);
    } finally {
      setIsLoadingLevels(false);
    }
  };

  const loadClasses = async (levelId: string) => {
    setIsLoadingClasses(true);
    try {
      // ⭐ On utilise /api/academic-classes (route BFF) pour récupérer les
      // ⭐ Charger les classes physiques et déduire les classes officielles créées.
      // Même pattern que "Liste des élèves" : /api/all-classes → dédupliquer par officialClass.id
      const res = await fetch(
        '/api/all-classes',
        { credentials: 'include' }
      );
      if (res.ok) {
        const data = await res.json();
        const physicalClasses = Array.isArray(data) ? data : (data?.data || []);
        // Dédupliquer par officialClass.id
        const officialMap = new Map<string, any>();
        for (const cls of physicalClasses) {
          if (cls.officialClass && !officialMap.has(cls.officialClass.id)) {
            officialMap.set(cls.officialClass.id, {
              id: cls.officialClass.id,
              name: cls.officialClass.name,
              levelId: cls.schoolLevelId,
              level: cls.schoolLevel,
            });
          }
        }
        const allClasses = Array.from(officialMap.values()).sort((a: any, b: any) => a.name.localeCompare(b.name));
        // Filtrer côté client par le niveau sélectionné.
        const selectedLevel = levels.find(l => l.id === levelId);
        const levelCode = selectedLevel?.code?.toUpperCase() || '';
        const levelName = selectedLevel?.name?.toUpperCase() || '';
        const filtered = allClasses.filter((c: any) => {
          const classLevelName = (c.level?.name || '').toUpperCase();
          const classLevelCode = (c.level?.code || '').toUpperCase();
          if (!levelCode && !levelName) return true;
          return classLevelName === levelName ||
                 classLevelCode === levelCode ||
                 classLevelName.includes(levelCode) ||
                 levelCode.includes(classLevelName);
        });
        setClasses(filtered);
      }
    } catch (e) {
      console.error('Failed to load academic classes:', e);
      setClasses([]);
    } finally {
      setIsLoadingClasses(false);
    }
  };

  const loadSeries = async (levelId: string) => {
    try {
      // ⭐ 2026-12-12 (audit global promoteur) — l'ancien endpoint
      //    `/api/education-series` N'EXISTAIT NI côté BFF ni côté backend
      //    (aucun @Controller('education-series')) → le sélecteur « Série »
      //    restait TOUJOURS vide dans le formulaire d'admission. Les séries
      //    réelles vivent sous `pedagogy/academic-series` (BFF :
      //    /api/pedagogy/academic-series, GET ?academicYearId=&levelId=).
      const yearId = academicYear?.id || formData.academicYearId;
      if (!yearId) return;
      const res = await fetch(
        `/api/pedagogy/academic-series?academicYearId=${encodeURIComponent(yearId)}&levelId=${encodeURIComponent(levelId)}`,
        { credentials: 'include' },
      );
      if (res.ok) {
        const data = await res.json();
        const list = Array.isArray(data) ? data : Array.isArray(data?.data) ? data.data : [];
        setSeries(list);
      }
    } catch (e) {
      // Les séries sont optionnelles (n'existent que pour le Secondaire)
    }
  };

  const handleInputChange = (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => {
    const { name, value, type } = e.target;
    setFormData(prev => ({
      ...prev,
      [name]: type === 'checkbox' ? (e.target as HTMLInputElement).checked : value
    }));
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    // ⭐ FIX: Validation basique — seuls firstName et lastName sont obligatoires.
    // Tous les autres champs (dateOfBirth, gender, placeOfBirth, nationality,
    // requestedLevelId, guardians, etc.) sont optionnels pour permettre une création
    // rapide d'élève avec juste le nom, et remplir les détails plus tard.
    if (!formData.firstName.trim() || !formData.lastName.trim()) {
      return;
    }

    setIsSubmitting(true);
    try {
      // Construire l'objet à envoyer au backend
      // schoolLevelId = requestedLevelId (le niveau souhaité EST le niveau scolaire)
      const payload = {
        academicYearId: formData.academicYearId,
        schoolLevelId: formData.requestedLevelId,
        firstName: formData.firstName.trim(),
        lastName: formData.lastName.trim(),
        gender: formData.gender || undefined,
        dateOfBirth: formData.birthDate || undefined,
        birthPlace: formData.birthPlace || undefined,
        nationality: formData.nationality || undefined,
        address: formData.address || undefined,
        requestedClassId: formData.requestedClassId || undefined,
        // ⭐ Nouveau champ : classe OFFICIELLE souhaitée (AcademicClass)
        requestedAcademicClassId: formData.requestedClassId || undefined,
        requestedSeriesId: formData.requestedSeriesId || undefined,
        wantsBilingual: false, // Supprimé du formulaire — déterminé par la config de l'école
        previousSchool: formData.previousSchool || undefined,
        previousLevel: formData.previousLevel || undefined,
        changeReason: formData.changeReason || undefined,
        // Statut élève (nouveau vs ancien) — détermine INSCRIPTION vs REINSCRIPTION
        isNewStudent: formData.isNewStudent,
        mainGuardianName: formData.mainGuardianName || undefined,
        mainGuardianPhone: formData.mainGuardianPhone || undefined,
        mainGuardianEmail: formData.mainGuardianEmail || undefined,
        mainGuardianRelationship: formData.mainGuardianRelationship || undefined,
        mainGuardianAddress: formData.mainGuardianAddress || undefined,
        mainGuardianProfession: formData.mainGuardianProfession || undefined,
        // ⭐ 2026-12-29 — SANTÉ & SPORT : aptitude sportive EPS + données
        //    médicales (POST /students/admissions et PATCH acceptent ces
        //    champs — allergies/chronicConditions/medications : textarea
        //    « une valeur par ligne » → array filtré).
        sportAptitude: formData.sportAptitude,
        // ⭐ null quand APTE : purge tout ancien motif d'inaptitude si
        //    l'opérateur repasse INAPTE → APTE (contrat : sportAptitudeComment nullable).
        sportAptitudeComment: formData.sportAptitude === 'INAPTE' ? (formData.sportAptitudeComment || undefined) : null,
        bloodType: formData.bloodType || undefined,
        allergies: splitLines(formData.allergies),
        chronicConditions: splitLines(formData.chronicConditions),
        medications: splitLines(formData.medications),
        emergencyContactName: formData.emergencyContactName || undefined,
        emergencyContactPhone: formData.emergencyContactPhone || undefined,
        medicalNotes: formData.medicalNotes || undefined,
      };

      await onSubmit(payload);
    } catch (e: any) {
      console.error('AdmissionForm submit error:', e);
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <form onSubmit={handleSubmit} className="space-y-8 py-2">
      {/* Section 1: Identité */}
      <div className="space-y-4">
        <div className="flex items-center gap-2 pb-2 border-b border-slate-100">
          <div className="p-1.5 bg-blue-50 rounded-lg">
            <User className="w-4 h-4 text-blue-600" />
          </div>
          <h3 className="text-sm font-bold text-slate-900 uppercase tracking-wider">Identité du Candidat</h3>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Nom *</label>
            <input
              name="lastName"
              value={formData.lastName}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: KOFFI"
              required
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Prénom(s) *</label>
            <input
              name="firstName"
              value={formData.firstName}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: Jean-Marie"
              required
            />
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Sexe</label>
            <select
              name="gender"
              value={formData.gender}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            >
              <option value="">Sélectionner</option>
              <option value="M">Masculin</option>
              <option value="F">Féminin</option>
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Date de Naissance</label>
            <input
              type="date"
              name="birthDate"
              value={formData.birthDate}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Lieu de Naissance</label>
            <input
              name="birthPlace"
              value={formData.birthPlace}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: Cotonou"
            />
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Nationalité</label>
            <input
              name="nationality"
              value={formData.nationality}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: Béninoise"
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Adresse</label>
            <input
              name="address"
              value={formData.address}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: Cotonou, Quartier Akpakpa"
            />
          </div>
        </div>
      </div>

      {/* Section 2: Voeux Académiques */}
      <div className="space-y-4">
        <div className="flex items-center gap-2 pb-2 border-b border-slate-100">
          <div className="p-1.5 bg-indigo-50 rounded-lg">
            <GraduationCap className="w-4 h-4 text-indigo-600" />
          </div>
          <h3 className="text-sm font-bold text-slate-900 uppercase tracking-wider">Vœux Académiques</h3>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Niveau Souhaité <span className="normal-case font-normal text-slate-400">(optionnel)</span></label>
            <select
              name="requestedLevelId"
              value={formData.requestedLevelId}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            >
              <option value="">Sélectionner un niveau</option>
              {levels.map(l => (
                <option key={l.id} value={l.id}>{l.label || l.code}</option>
              ))}
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Classe Souhaitée (Optionnel)</label>
            <select
              name="requestedClassId"
              value={formData.requestedClassId}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            >
              <option value="">Aucune préférence</option>
              {classes.map(c => (
                <option key={c.id} value={c.id}>{c.name || c.code}</option>
              ))}
              {/* Fallback : si requestedClassId (depuis initialData) n'est pas dans
                  la liste chargée (ex: classe supprimée, ou level filter mismatch),
                  on l'ajoute manuellement pour qu'il soit visible dans le select. */}
              {formData.requestedClassId &&
                !classes.some(c => c.id === formData.requestedClassId) && (
                <option value={formData.requestedClassId}>
                  Classe {formData.requestedClassId.substring(0, 8)}… ( hors liste)
                </option>
              )}
            </select>
          </div>
        </div>

        {series.length > 0 && (
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Série Souhaitée (Optionnel)</label>
            <select
              name="requestedSeriesId"
              value={formData.requestedSeriesId}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            >
              <option value="">Aucune préférence</option>
              {series.map(s => (
                <option key={s.id} value={s.id}>{s.name || s.code}</option>
              ))}
            </select>
          </div>
        )}

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Établissement Précédent</label>
            <input
              name="previousSchool"
              value={formData.previousSchool}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: École Primaire Publique de Cotonou"
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Dernier Niveau Fréquenté</label>
            <input
              name="previousLevel"
              value={formData.previousLevel}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: CE1, 5ème, Maternelle 2..."
            />
          </div>
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-bold text-slate-500 uppercase">Motif de Changement (Optionnel)</label>
          <input
            name="changeReason"
            value={formData.changeReason}
            onChange={handleInputChange}
            className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            placeholder="Ex: Déménagement, recherche de meilleure qualité pédagogique..."
          />
        </div>

        {/* ─── Statut élève : Nouveau vs Ancien ───
            Détermine le type de frais à appliquer :
            - Nouvel élève → frais d'INSCRIPTION
            - Ancien élève → frais de RÉINSCRIPTION */}
        <div className="bg-blue-50 border border-blue-200 rounded-xl p-4 space-y-3">
          <div className="flex items-center gap-2">
            <div className="text-xs font-bold text-blue-700 uppercase">Statut de l'élève</div>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <button
              type="button"
              onClick={() => setFormData({ ...formData, isNewStudent: true })}
              className={`text-left p-3 rounded-lg border transition-all ${
                formData.isNewStudent
                  ? 'border-blue-500 bg-white ring-2 ring-blue-200'
                  : 'border-slate-200 bg-white/50 hover:border-slate-300'
              }`}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={`w-4 h-4 rounded-full border-2 ${formData.isNewStudent ? 'border-blue-500 bg-blue-500' : 'border-slate-300'}`} />
                <span className="text-sm font-semibold text-slate-900">Nouvel élève</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">Première inscription dans l'école → Frais d'inscription</p>
            </button>
            <button
              type="button"
              onClick={() => setFormData({ ...formData, isNewStudent: false })}
              className={`text-left p-3 rounded-lg border transition-all ${
                !formData.isNewStudent
                  ? 'border-blue-500 bg-white ring-2 ring-blue-200'
                  : 'border-slate-200 bg-white/50 hover:border-slate-300'
              }`}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={`w-4 h-4 rounded-full border-2 ${!formData.isNewStudent ? 'border-blue-500 bg-blue-500' : 'border-slate-300'}`} />
                <span className="text-sm font-semibold text-slate-900">Ancien élève</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">Déjà inscrit les années précédentes → Frais de réinscription</p>
            </button>
          </div>
        </div>
      </div>

      {/* Section 3: Responsable Légal */}
      <div className="space-y-4">
        <div className="flex items-center gap-2 pb-2 border-b border-slate-100">
          <div className="p-1.5 bg-amber-50 rounded-lg">
            <Users className="w-4 h-4 text-amber-600" />
          </div>
          <h3 className="text-sm font-bold text-slate-900 uppercase tracking-wider">Responsable Légal Principal</h3>
        </div>

        <div className="space-y-4">
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            <div className="space-y-1.5 md:col-span-2">
              <label className="text-xs font-bold text-slate-500 uppercase">Nom complet du responsable</label>
              <input
                name="mainGuardianName"
                value={formData.mainGuardianName}
                onChange={handleInputChange}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
                placeholder="Ex: M. KOFFI Emmanuel"
              />
            </div>
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Lien de parenté</label>
              <select
                name="mainGuardianRelationship"
                value={formData.mainGuardianRelationship}
                onChange={handleInputChange}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              >
                <option value="PÈRE">Père</option>
                <option value="MÈRE">Mère</option>
                <option value="TUTEUR">Tuteur légal</option>
                <option value="ONCLE">Oncle</option>
                <option value="TANTE">Tante</option>
                <option value="GRAND-PARENT">Grand-parent</option>
                <option value="FRÈRE/SŒUR">Frère / Sœur</option>
                <option value="AUTRE">Autre</option>
              </select>
            </div>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Téléphone</label>
              <PhoneInput
                value={formData.mainGuardianPhone}
                onChange={(value) => setFormData(prev => ({ ...prev, mainGuardianPhone: value }))}
                name="mainGuardianPhone"
              />
            </div>
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">E-mail</label>
              <input
                type="email"
                name="mainGuardianEmail"
                value={formData.mainGuardianEmail}
                onChange={handleInputChange}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
                placeholder="Ex: emmanuel.koffi@email.com"
              />
            </div>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Adresse du Responsable</label>
              <input
                name="mainGuardianAddress"
                value={formData.mainGuardianAddress}
                onChange={handleInputChange}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
                placeholder="Ex: Cotonou, Quartier Akpakpa"
              />
            </div>
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Profession</label>
              <input
                name="mainGuardianProfession"
                value={formData.mainGuardianProfession}
                onChange={handleInputChange}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
                placeholder="Ex: Comptable, Enseignant, Commerçant..."
              />
            </div>
          </div>
        </div>
      </div>

      {/* ⭐ 2026-12-29 — Section 4 : Données médicales & aptitude sportive
          (même formulaire de champs que l'étape « Santé & Sport » du wizard
          d'inscription — les valeurs serviront au suivi médical (infirmerie)
          et conditionnent la participation aux activités sportives (EPS)). */}
      <div className="space-y-4">
        <div className="flex items-center gap-2 pb-2 border-b border-slate-100">
          <div className="p-1.5 bg-rose-50 rounded-lg">
            <HeartPulse className="w-4 h-4 text-rose-600" />
          </div>
          <h3 className="text-sm font-bold text-slate-900 uppercase tracking-wider">Données médicales & aptitude sportive</h3>
        </div>

        <p className="text-xs text-slate-500 leading-relaxed">
          Ces informations serviront au suivi médical (infirmerie) et conditionnent la
          participation aux activités sportives (EPS). Un élève déclaré inapte ne sera
          pas noté en EPS. Tout est optionnel.
        </p>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Groupe sanguin</label>
            <select
              name="bloodType"
              value={formData.bloodType}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            >
              <option value="">— Non renseigné —</option>
              {BLOOD_TYPES.map(bt => <option key={bt} value={bt}>{bt}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Nom du contact d'urgence</label>
            <input
              name="emergencyContactName"
              value={formData.emergencyContactName}
              onChange={handleInputChange}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder="Ex: M. KOFFI Emmanuel (père)"
            />
          </div>
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-bold text-slate-500 uppercase">Téléphone du contact d'urgence</label>
          <input
            name="emergencyContactPhone"
            value={formData.emergencyContactPhone}
            onChange={handleInputChange}
            className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            placeholder="Ex: +229 97 00 00 00"
          />
        </div>

        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Allergies <span className="normal-case font-normal text-slate-400">(une par ligne)</span></label>
            <textarea
              name="allergies"
              value={formData.allergies}
              onChange={handleInputChange}
              rows={3}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder={'Ex :\nArachide\nPénicilline'}
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Maladies chroniques <span className="normal-case font-normal text-slate-400">(une par ligne)</span></label>
            <textarea
              name="chronicConditions"
              value={formData.chronicConditions}
              onChange={handleInputChange}
              rows={3}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder={'Ex :\nAsthme\nDrépanocytose'}
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Traitements en cours <span className="normal-case font-normal text-slate-400">(une par ligne)</span></label>
            <textarea
              name="medications"
              value={formData.medications}
              onChange={handleInputChange}
              rows={3}
              className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
              placeholder={'Ex :\nVentoline'}
            />
          </div>
        </div>

        <div className="space-y-1.5">
          <label className="text-xs font-bold text-slate-500 uppercase">Observations</label>
          <textarea
            name="medicalNotes"
            value={formData.medicalNotes}
            onChange={handleInputChange}
            rows={2}
            className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
            placeholder="Observations complémentaires pour l'infirmerie..."
          />
        </div>

        {/* Aptitude sportive (EPS) — APTE par défaut / INAPTE */}
        <div className="bg-slate-50 border border-slate-200 rounded-xl p-4 space-y-3">
          <div className="text-xs font-bold text-slate-700 uppercase">Aptitude sportive (EPS)</div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <button
              type="button"
              onClick={() => setFormData({ ...formData, sportAptitude: 'APTE' })}
              className={`text-left p-3 rounded-lg border transition-all ${
                formData.sportAptitude === 'APTE'
                  ? 'border-emerald-500 bg-emerald-50 ring-2 ring-emerald-200'
                  : 'border-slate-200 bg-white hover:border-slate-300'
              }`}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={`w-4 h-4 rounded-full border-2 ${formData.sportAptitude === 'APTE' ? 'border-emerald-600 bg-emerald-600' : 'border-slate-300'}`} />
                <span className="text-sm font-semibold text-slate-900">APTE</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">L'élève peut participer aux activités sportives et être noté en EPS.</p>
            </button>
            <button
              type="button"
              onClick={() => setFormData({ ...formData, sportAptitude: 'INAPTE' })}
              className={`text-left p-3 rounded-lg border transition-all ${
                formData.sportAptitude === 'INAPTE'
                  ? 'border-red-500 bg-red-50 ring-2 ring-red-200'
                  : 'border-slate-200 bg-white hover:border-slate-300'
              }`}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={`w-4 h-4 rounded-full border-2 ${formData.sportAptitude === 'INAPTE' ? 'border-red-600 bg-red-600' : 'border-slate-300'}`} />
                <span className="text-sm font-semibold text-slate-900">INAPTE</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">L'élève ne sera pas noté en EPS (dispense médicale).</p>
            </button>
          </div>
          {formData.sportAptitude === 'INAPTE' && (
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Motif / précisions <span className="normal-case font-normal text-slate-400">(certificat médical, durée…)</span></label>
              <textarea
                name="sportAptitudeComment"
                value={formData.sportAptitudeComment}
                onChange={handleInputChange}
                rows={2}
                className="w-full px-4 py-2.5 bg-slate-50 border border-slate-200 rounded-xl focus:ring-2 focus:ring-blue-500 outline-none text-sm transition-all"
                placeholder="Ex : inapte partielle au certificat médical du 12/09/2026, durée 3 mois"
              />
            </div>
          )}
        </div>
      </div>

      {/* Hidden field for academic year */}
      <input type="hidden" name="academicYearId" value={formData.academicYearId} />

      {/* Submit button — VISIBLE et fonctionnel */}
      <div className="flex justify-end pt-2 border-t border-slate-100">
        <button
          type="submit"
          disabled={isSubmitting}
          className="inline-flex items-center gap-2 px-6 py-3 bg-blue-600 hover:bg-blue-700 disabled:opacity-50 text-white rounded-xl text-sm font-semibold shadow-md transition-all"
        >
          {isSubmitting ? (
            <><Loader2 className="w-4 h-4 animate-spin" /> Enregistrement…</>
          ) : (
            <><Save className="w-4 h-4" /> Enregistrer le dossier</>
          )}
        </button>
      </div>
    </form>
  );
}
