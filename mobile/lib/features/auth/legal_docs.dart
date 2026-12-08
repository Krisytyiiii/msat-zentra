// The school's published Terms of Use and Privacy Policy, ported from the web
// `/terms` and `/privacy` pages so the mobile sign-in footer can open them
// in-app (no web host is configured for the native app).
//
// Keep this copy in step with `frontend/src/app/terms/page.tsx` and
// `frontend/src/app/privacy/page.tsx`. Paragraphs and bullets may mark a run
// as bold with `**…**`; everything else renders as plain text.

enum LegalKind { terms, privacy }

class LegalDoc {
  const LegalDoc({
    required this.kind,
    required this.title,
    required this.intro,
    required this.updated,
    required this.sections,
  });

  final LegalKind kind;
  final String title;
  final String intro;
  final String updated;
  final List<LegalSection> sections;

  String get eyebrow => kind == LegalKind.privacy ? 'Privacy' : 'Terms';

  String get otherLabel =>
      kind == LegalKind.privacy ? 'Terms of Use' : 'Privacy Policy';

  LegalDoc get otherDoc =>
      kind == LegalKind.privacy ? legalTermsDoc : legalPrivacyDoc;
}

class LegalSection {
  const LegalSection({required this.title, required this.blocks});
  final String title;
  final List<LegalBlock> blocks;
}

sealed class LegalBlock {
  const LegalBlock();
}

class LegalParagraph extends LegalBlock {
  const LegalParagraph(this.text);
  final String text;
}

class LegalBullets extends LegalBlock {
  const LegalBullets(this.items);
  final List<String> items;
}

/// Resolves a `/legal/:kind` path segment; anything unknown reads as Terms.
LegalDoc legalDocFor(String? kind) =>
    kind == 'privacy' ? legalPrivacyDoc : legalTermsDoc;

const legalTermsDoc = LegalDoc(
  kind: LegalKind.terms,
  title: 'Terms of Use',
  intro:
      'The rules for using Zentra responsibly and for keeping the school’s '
      'records accurate, confidential and trustworthy.',
  updated: '3 December 2026',
  sections: [
    LegalSection(
      title: '1. Accepting these terms',
      blocks: [
        LegalParagraph(
          'Zentra is provided by **Mati School of Arts and Trades (MSAT)** for '
          'its learners, parents or guardians, and staff. By signing in or '
          'using the system, you agree to these Terms of Use and to the '
          'school’s privacy practices described in the Privacy Policy. If you '
          'do not agree, do not use Zentra and contact the school ICT office.',
        ),
      ],
    ),
    LegalSection(
      title: '2. Accounts and eligibility',
      blocks: [
        LegalBullets([
          'Accounts are issued for a specific role. Learners and parents may '
              'sign up through the school’s registration flow; staff accounts '
              'are provisioned or self-registered and then approved by the '
              'system administrator.',
          'Choose a strong password, keep it private, and never share an '
              'account or let another person use your session.',
          'The information you give at sign-up — name, email, LRN, grade and '
              'section, contact number — must be accurate and your own. '
              'Impersonation or false registration is not allowed.',
          'You are responsible for activity under your account. Tell the '
              'school ICT office at once if you suspect your account is '
              'compromised.',
        ]),
      ],
    ),
    LegalSection(
      title: '3. Acceptable use',
      blocks: [
        LegalParagraph(
          'You may use Zentra only for legitimate school purposes. You must '
          'not:',
        ),
        LegalBullets([
          'access, attempt to access, or probe records, desks or accounts '
              'outside your role;',
          'share, screenshot, copy or redistribute learner, parent or staff '
              'information without authority;',
          'alter grades, attendance, cases, records or documents except as '
              'part of your assigned duties and through the proper workflow;',
          'upload malware, attempt to disrupt the service, or use automated '
              'tools to scrape or overload the system;',
          'use the messaging, referral or record features to harass, '
              'threaten or discriminate against anyone;',
          'use another person’s identity, an unapproved account, or a '
              'suspended account to enter the system.',
        ]),
        LegalParagraph(
          'The school may monitor, log and review activity for security, '
          'audit and record-integrity purposes. Access that violates these '
          'rules may be suspended while it is investigated.',
        ),
      ],
    ),
    LegalSection(
      title: '4. Records, grades and corrections',
      blocks: [
        LegalBullets([
          'Teachers encode scores, attendance and anecdotal records for their '
              'assigned classes; advisers monitor their own section; the '
              'registry desks handle SF10 and finals records for their grade '
              'band.',
          'A subject teacher’s locked final grade is the official mark for '
              'that term. It is treated as final unless corrected through the '
              'school’s formal correction process.',
          'You may request a correction of a personal detail or a record you '
              'believe is wrong through the relevant desk — the adviser, the '
              'registry or the school ICT office. Do not attempt to change '
              'records by any other means.',
          'Official documents such as the SF10 follow a verification, '
              'validation and release workflow. Generated or uploaded files '
              'must not be edited outside that workflow.',
        ]),
      ],
    ),
    LegalSection(
      title: '5. Confidentiality',
      blocks: [
        LegalParagraph(
          'Information available through Zentra is confidential to the school '
          'and to the people it concerns. Guidance, counseling, clinic, '
          'home-visit and ADM records are restricted to the authorised desks. '
          'Staff must handle learner information in line with DepEd rules and '
          'the school’s privacy practices; learners and parents must not '
          'republish records that belong to others.',
        ),
      ],
    ),
    LegalSection(
      title: '6. Availability and changes',
      blocks: [
        LegalParagraph(
          'The school works to keep Zentra available and accurate, but access '
          'may be interrupted for maintenance, updates, network issues or '
          'circumstances beyond its control. Features may be added, changed '
          'or retired as the school’s processes and DepEd requirements '
          'evolve. Where a record must be submitted on time, do not wait '
          'until the deadline to check it.',
        ),
      ],
    ),
    LegalSection(
      title: '7. Suspension and termination',
      blocks: [
        LegalParagraph(
          'Access may be suspended or removed if an account is used against '
          'these terms, if it is required for an investigation, or when a '
          'learner graduates or leaves, or a staff member changes role or '
          'leaves the school. Where possible, the school will tell you why '
          'and how to raise a concern about the decision.',
        ),
      ],
    ),
    LegalSection(
      title: '8. Ownership',
      blocks: [
        LegalParagraph(
          'Zentra, its interface and its code belong to their respective '
          'owners. Learner, academic and school records remain the property '
          'of the school and its learners, subject to DepEd and applicable '
          'law. These terms do not give you any right to copy or reuse the '
          'system itself.',
        ),
      ],
    ),
    LegalSection(
      title: '9. Responsibility',
      blocks: [
        LegalParagraph(
          'Zentra is a school tool, not a substitute for official school '
          'processes. The school is responsible for the records it keeps and '
          'for following DepEd rules; you are responsible for using the '
          'system lawfully, honestly and only for your role. To the extent '
          'permitted by law and school policy, the school is not liable for '
          'loss caused by misuse of an account, by information a user shares '
          'against these terms, or by outages outside its reasonable '
          'control.',
        ),
      ],
    ),
    LegalSection(
      title: '10. Changes to these terms',
      blocks: [
        LegalParagraph(
          'The school may update these terms when Zentra changes or when '
          'school or DepEd rules require it. The version in force is the one '
          'published here with the latest “last updated” date. Continued use '
          'after an update means you accept the revised terms.',
        ),
      ],
    ),
    LegalSection(
      title: '11. Contact',
      blocks: [
        LegalParagraph(
          'Questions about these terms, account issues or access concerns can '
          'be raised with the school ICT office or the Office of the '
          'Principal of Mati School of Arts and Trades.',
        ),
      ],
    ),
  ],
);

const legalPrivacyDoc = LegalDoc(
  kind: LegalKind.privacy,
  title: 'Privacy Policy',
  intro:
      'Zentra holds the academic and support records of Mati School of Arts '
      'and Trades. This policy explains what is collected, who can see it, '
      'and how it is protected.',
  updated: '3 December 2026',
  sections: [
    LegalSection(
      title: '1. About this policy',
      blocks: [
        LegalParagraph(
          'Zentra is the Student Information & Management System (SIMS) of '
          '**Mati School of Arts and Trades (MSAT)**, used for learners in '
          'Grades 7 to 12 under the Department of Education’s trimester '
          'calendar. This policy explains what information Zentra holds, why '
          'the school holds it, who can see it, and how it is protected.',
        ),
        LegalParagraph(
          'The school is the personal information controller for the records '
          'kept in Zentra. This policy applies to everyone with an account — '
          'students, parents or guardians, teachers, advisers, guidance '
          'counselors, nurses, ADM coordinators, record keepers, registrars, '
          'the principal and system administrators — and to anyone who '
          'visits the sign-in pages.',
        ),
      ],
    ),
    LegalSection(
      title: '2. Information we collect',
      blocks: [
        LegalParagraph(
          'Zentra only holds information the school needs to run its academic '
          'and support work.',
        ),
        LegalBullets([
          '**Account and identity data** — name, school email, role, employee '
              'ID or learner reference number (LRN), grade level, section '
              'and, where provided, a contact number. Contact numbers are '
              'stored encrypted at rest.',
          '**Academic records** — class assignments, written work, '
              'performance tasks and exam scores, DepEd-transmuted grades, '
              'final grades and their lock status, and school-year and '
              'trimester placement.',
          '**Attendance** — daily AM/PM and per-subject attendance, '
              'subject-average presence, and the absence records generated '
              'by the school’s attendance rules.',
          '**Learner support records** — anecdotal records (GCForm-01), '
              'referrals, counseling and clinic sessions, health and '
              'home-visit notes, interventions, and ADM (Alternative '
              'Delivery Mode) case files, meetings, modules and devices.',
          '**Official records** — SF10 learner permanent records, their '
              'uploaded versions, generated files, verification, validation '
              'and release history.',
          '**Operational data** — sign-in events, session activity used for '
              'the presence view, audit logs of record changes, '
              'notifications, and preferences such as the selected school '
              'year and trivia/notification markers stored in your browser.',
          '**Google sign-in data** — if you choose “Continue with Google”, '
              'the school receives your verified email address and basic '
              'profile from Google through Supabase sign-in. Zentra never '
              'receives your Google password.',
        ]),
      ],
    ),
    LegalSection(
      title: '3. Why we use it',
      blocks: [
        LegalBullets([
          'To enroll learners, assign sections and subjects, and keep class '
              'rosters accurate.',
          'To record and report grades, attendance and learner progress each '
              'trimester.',
          'To identify learners who may need academic or wellbeing support '
              'and to follow through with referrals, counseling, clinic '
              'care, home visits and interventions.',
          'To prepare and release official documents such as the SF10, honor '
              'rolls and school reports.',
          'To keep an auditable trail of who changed what, to resolve '
              'disputes and to protect the integrity of official records.',
          'To operate and secure the system, including detecting misuse and '
              'unauthorised access.',
        ]),
      ],
    ),
    LegalSection(
      title: '4. Confidential and sensitive records',
      blocks: [
        LegalParagraph(
          'Guidance, counseling, clinic, home-visit and ADM records can '
          'contain sensitive personal information. These are marked '
          'confidential inside Zentra and are visible only to the desks '
          'responsible for that work — for example, the guidance counselor, '
          'the school nurse, the ADM coordinator and, where the case '
          'concerns their own section, the learner’s adviser. The principal '
          'may review them in the exercise of supervisory duties. They are '
          'never shown to other learners, to other parents, or to staff '
          'outside the case.',
        ),
        LegalParagraph(
          'Staff are bound by DepEd rules on the confidentiality of learner '
          'records. Access is granted for the performance of a role, not for '
          'personal curiosity.',
        ),
      ],
    ),
    LegalSection(
      title: '5. Who can see your information',
      blocks: [
        LegalParagraph(
          'Access in Zentra is role-based and, where relevant, limited by '
          'grade band. A subject teacher sees the classes assigned to them; '
          'an adviser sees their own section; a record keeper handles Grades '
          '7–10 and a registrar Grades 11–12; the principal sees whole-school '
          'academic data; and a system administrator manages accounts and '
          'system settings without routinely reading case files.',
        ),
        LegalParagraph(
          'The school does not sell personal information. Information is '
          'shared only with DepEd and other offices when required by law or '
          'official report, with service providers that host the system '
          '(database, authentication and file storage), and with you or your '
          'parent/guardian on request.',
        ),
      ],
    ),
    LegalSection(
      title: '6. How we protect it',
      blocks: [
        LegalBullets([
          'Passwords are stored as one-way hashes and are never readable by '
              'school staff.',
          'Sessions use short-lived access tokens with a protected refresh '
              'cookie; signing out ends the session.',
          'Database row-level security and server-side guards enforce role '
              'and grade-band access, so a desk cannot read records it does '
              'not own even if a screen is manipulated.',
          'Contact numbers are encrypted at rest; uploaded files are stored '
              'in private storage buckets.',
          'Changes to grades, records, cases and accounts are written to an '
              'audit log.',
        ]),
      ],
    ),
    LegalSection(
      title: '7. How long we keep it',
      blocks: [
        LegalParagraph(
          'Academic, attendance, SF10 and support records are retained for as '
          'long as DepEd and school records rules require, which for '
          'permanent learner records generally extends beyond a learner’s '
          'stay at MSAT. Released SF10 records are kept as archived vault '
          'copies and are not rewritten. Audit logs, notifications and '
          'sign-in events are kept for the operational period needed to '
          'secure the system and investigate issues, then removed or '
          'anonymised. Local browser preferences can be cleared at any time '
          'from your browser settings.',
        ),
      ],
    ),
    LegalSection(
      title: '8. Your choices and rights',
      blocks: [
        LegalParagraph(
          'You may ask what information the school holds about you or your '
          'child, request a correction of inaccurate details, and raise a '
          'concern about how a record is used or shared. In practice:',
        ),
        LegalBullets([
          'Students and parents may raise academic or attendance corrections '
              'with the class adviser or the registry desk.',
          'Corrections to grades follow the teacher’s grading record and the '
              'desk that locked the final grade; a locked final is treated '
              'as the official mark unless formally corrected.',
          'Account, access and security concerns go to the school ICT office '
              'or system administrator.',
          'Confidential case concerns go to the guidance counselor, school '
              'nurse or ADM coordinator handling the case, or to the Office '
              'of the Principal.',
        ]),
      ],
    ),
    LegalSection(
      title: '9. Cookies and browser storage',
      blocks: [
        LegalParagraph(
          'Zentra uses a secure refresh cookie to keep you signed in, and '
          'browser storage to remember your selected school year and term, '
          'notification read state, and layout preferences. These are used '
          'to run the system, not for advertising. Clearing your browser '
          'storage signs you out and resets those preferences.',
        ),
      ],
    ),
    LegalSection(
      title: '10. Changes to this policy',
      blocks: [
        LegalParagraph(
          'The school may update this policy when Zentra gains new features '
          'or when DepEd guidance changes. The current version always '
          'carries the “last updated” date above, and material changes will '
          'be communicated through the system or official school channels.',
        ),
      ],
    ),
    LegalSection(
      title: '11. Contact',
      blocks: [
        LegalParagraph(
          'For privacy questions or requests, contact the school ICT office '
          'or the Office of the Principal of Mati School of Arts and Trades. '
          'Please include your name, role and the record or account '
          'concerned so the request can be routed to the right desk.',
        ),
      ],
    ),
  ],
);
