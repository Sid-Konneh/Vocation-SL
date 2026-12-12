import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vocation_sl/core/errors.dart';
import 'package:vocation_sl/data/backend/market_backend.dart';
import 'package:vocation_sl/models/models.dart';
import 'package:vocation_sl/providers/job_providers.dart';

Job _job(String id, String title, {Industry industry = Industry.ngo, String location = 'Freetown', int days = 10}) => Job(
      id: id,
      title: title,
      companyId: 'co-1',
      location: location,
      employmentType: EmploymentType.fullTime,
      workMode: WorkMode.onsite,
      industry: industry,
      experienceLevel: ExperienceLevel.mid,
      salaryMin: null,
      salaryMax: null,
      postedAt: DateTime.now(),
      deadline: DateTime.now().add(Duration(days: days)),
      about: '',
      description: '',
      responsibilities: const [],
      requirements: const [],
      preferred: const [],
      skills: const [],
      benefits: const [],
      status: JobStatus.published,
    );

GigTask _task({int? budget = 150}) => GigTask(
      id: '',
      clientId: '',
      title: 'Fix a leaking kitchen tap',
      category: 'Plumbing',
      description: 'The kitchen tap drips all day. Bring your own tools please.',
      createdAt: DateTime.now(),
      budget: budget,
      location: 'Bo',
    );

void main() {
  group('Similar jobs', () {
    test('ranks jobs with the same kind of title and field first, and skips closed and the same job', () {
      final job = _job('a', 'MEAL Officer (Welthungerhilfe)');
      final picks = pickSimilarJobs(job, [
        job,
        _job('b', 'MEAL Manager (GOAL)'),
        _job('c', 'Driver', industry: Industry.logistics, location: 'Bo'),
        _job('d', 'MEAL Coordinator', days: -1), // closed
        _job('e', 'Finance Officer', industry: Industry.finance, location: 'Kenema'),
        _job('f', 'Health MEAL Manager', industry: Industry.healthcare),
      ]);
      expect(picks.map((j) => j.id), ['b', 'f']);
    });

    test('ignores the employer name in brackets and generic words', () {
      final a = _job('a', 'Programme Officer (Concern Worldwide)');
      final b = _job('b', 'Finance Officer (Concern Worldwide)', industry: Industry.finance, location: 'Kenema');
      expect(similarJobScore(a, b), lessThan(3));
    });
  });

  group('Mami-Koker', () {
    test('nothing can be posted before the rules are accepted', () async {
      final b = DemoMarketBackend();
      expect(() => b.postTask(_task()), throwsA(isA<ValidationException>()));
      await b.acceptGigTerms();
      expect((await b.postTask(_task())).status, GigTaskStatus.open);
    });

    test('blocks posts that ask for a fee up front', () async {
      final b = DemoMarketBackend()..acceptGigTerms();
      await b.acceptGigTerms();
      final scam = GigTask(
        id: '',
        clientId: '',
        title: 'Office cleaner wanted now',
        category: 'Cleaning',
        description: 'Pay the registration fee of SLE 100 first, then start work.',
        createdAt: DateTime.now(),
      );
      expect(() => b.postTask(scam), throwsA(isA<ValidationException>()));
    });

    test('offer, choose, chat, mark done and rate', () async {
      final b = DemoMarketBackend(userId: 'client', userName: 'Aminata');
      await b.acceptGigTerms(); // settings are per backend in the demo: both users share them
      final task = await b.postTask(_task());

      // The client can't offer on their own task.
      expect(() => b.sendOffer(task.id, 120, 1, 'I can fix it today.'), throwsA(isA<ValidationException>()));

      b
        ..userId = 'worker'
        ..userName = 'Mohamed';
      await b.sendOffer(task.id, 120, 1, 'I can fix it today with my own tools.');
      expect((await b.task(task.id)).offersCount, 1);
      final threads = await b.threads();
      expect(threads.single.otherName('worker'), 'Aminata');
      expect((await b.messages(threads.single.id)).single.body, startsWith('Offer: SLE 120.'));
      // A worker can't choose themselves.
      final offer = (await b.myOffers()).single;
      expect(() => b.acceptOffer(offer.id), throwsA(isA<ValidationException>()));

      b.userId = 'client';
      await b.acceptOffer(offer.id);
      var t = await b.task(task.id);
      expect(t.status, GigTaskStatus.assigned);
      expect(t.workerId, 'worker');
      // Can't rate before the work is done.
      expect(() => b.review(task.id, 5, ''), throwsA(isA<ValidationException>()));
      await b.sendMessage(threads.single.id, 'Please come at 10am.');
      await b.setTaskStatus(task.id, GigTaskStatus.done);
      t = await b.task(task.id);
      expect(t.status, GigTaskStatus.done);
      await b.review(task.id, 5, 'Quick and tidy');
      expect(() => b.review(task.id, 4, ''), throwsA(isA<ValidationException>()));

      final s = await b.userSummary('worker');
      expect(s.rating, 5);
      expect(s.doneAsWorker, 1);
    });

    test('reopening a task frees it for new offers', () async {
      final b = DemoMarketBackend(userId: 'client');
      await b.acceptGigTerms();
      final task = await b.postTask(_task());
      b.userId = 'worker';
      await b.sendOffer(task.id, 100, null, 'I am a trained plumber in Bo.');
      final offer = (await b.myOffers()).single;
      b.userId = 'client';
      await b.acceptOffer(offer.id);
      await b.setTaskStatus(task.id, GigTaskStatus.open);
      final t = await b.task(task.id);
      expect(t.status, GigTaskStatus.open);
      expect(t.workerId, isNull);
      expect((await b.offersFor(task.id)).single.status, GigOfferStatus.declined);
    });

    test('at most 5 open tasks per person', () async {
      final b = DemoMarketBackend();
      await b.acceptGigTerms();
      for (var i = 0; i < 5; i++) {
        await b.postTask(_task());
      }
      expect(() => b.postTask(_task()), throwsA(isA<ValidationException>()));
    });

    test('services show prices and can be paused', () async {
      final b = DemoMarketBackend(userId: 'w', userName: 'Fatmata');
      await b.acceptGigTerms();
      final s = await b.saveService(const GigService(
        id: '',
        workerId: '',
        title: 'Dresses and school uniforms',
        category: 'Tailoring',
        description: 'Ten years sewing dresses, suits and school uniforms in Makeni.',
        price: 250,
        location: 'Makeni',
      ));
      expect(s.priceLabel, 'From SLE 250 per job');
      expect(await b.services(), hasLength(1));
      await b.saveService(GigService(
        id: s.id,
        workerId: 'w',
        title: s.title,
        category: s.category,
        description: s.description,
        price: s.price,
        location: s.location,
        status: GigServiceStatus.paused,
      ));
      expect(await b.services(), isEmpty);
      expect(await b.myServices(), hasLength(1));
    });

    test('voice notes and photos can be sent without text, up to 5 files', () async {
      final b = DemoMarketBackend(userId: 'client');
      await b.acceptGigTerms();
      final task = await b.postTask(_task());
      b.userId = 'worker';
      await b.sendOffer(task.id, 100, null, 'I am a trained plumber in Bo.');
      final th = (await b.threads()).single;
      final voice = await b.uploadGigFile(Uint8List.fromList([1, 2, 3]), 'note.m4a', GigFileKind.audio, contentType: 'audio/mp4', durationMs: 4000);
      expect(voice.path, startsWith('worker/'));
      await b.sendMessage(th.id, '', attachments: [voice]);
      expect((await b.threads()).single.lastMessage, '🎤 Voice note');
      final last = (await b.messages(th.id)).last;
      expect(last.attachments.single.durationMs, 4000);
      expect(GigAttachment.fromJson(voice.toJson()).kind, GigFileKind.audio);
      expect(() => b.sendMessage(th.id, 'six', attachments: List.filled(6, voice)), throwsA(isA<ValidationException>()));
    });

    test('money is shown in SLE with thousands separators', () {
      expect(gigMoney(1500000), 'SLE 1,500,000');
      expect(gigMoney(null), 'Open to offers');
    });
  });

  group('Tenders', () {
    Tender tender({DateTime? deadline, String email = 'bids@example.org'}) => Tender(
          id: '',
          title: 'Supply of office chairs',
          issuer: 'Test NGO',
          category: TenderCategory.goods,
          deadline: deadline ?? DateTime.now().add(const Duration(days: 10)),
          submitEmail: email,
        );

    test('only employers and admins can post tenders', () async {
      final seeker = DemoMarketBackend();
      expect((await seeker.settings()).canPostTender, isFalse);
      expect(() => seeker.submitTender(tender()), throwsA(isA<ValidationException>()));
      expect((await DemoMarketBackend(company: 'Test NGO').settings()).canPostTender, isTrue);
      expect((await DemoMarketBackend(isAdmin: true).settings()).canPostTender, isTrue);
    });

    test('tender and task alerts are on unless switched off', () async {
      final b = DemoMarketBackend();
      final s = await b.settings();
      expect(s.tenderAlerts && s.gigAlerts, isTrue);
      expect(MarketSettings.fromJson(const {}).tenderAlerts, isTrue);
      await b.setAlerts(tenders: false);
      expect((await b.settings()).tenderAlerts, isFalse);
    });

    test('tenders from employers wait for approval; admins can publish', () async {
      final b = DemoMarketBackend(company: 'Test NGO');
      final t = await b.submitTender(tender(), publish: true);
      expect(t.status, TenderStatus.pending);
      expect(await b.tenders(), isEmpty);
      b.isAdmin = true;
      await b.reviewTender(t.id, TenderStatus.published);
      expect((await b.tenders()).single.isOpen, isTrue);
      final direct = await b.submitTender(tender(), publish: true);
      expect(direct.status, TenderStatus.published);
    });

    test('needs a future closing date and a way to submit', () async {
      final b = DemoMarketBackend(company: 'Test NGO');
      expect(() => b.submitTender(tender(deadline: DateTime.now().subtract(const Duration(days: 1)))), throwsA(isA<ValidationException>()));
      expect(() => b.submitTender(tender(email: '')), throwsA(isA<ValidationException>()));
    });

    test('closed tenders are listed after open ones', () async {
      final b = DemoMarketBackend(isAdmin: true);
      await b.submitTender(tender(deadline: DateTime.now().add(const Duration(days: 20))), publish: true);
      await b.submitTender(tender(deadline: DateTime.now().add(const Duration(days: 2))), publish: true);
      final list = await b.tenders();
      expect(list.first.deadline.isBefore(list.last.deadline), isTrue);
    });
  });

  group('Alerts', () {
    test('alerts keep the page they open', () {
      final n = AppNotification.fromJson({
        'id': 'n1',
        'user_id': 'u1',
        'type': 'tender',
        'title': 'New tender',
        'created_at': DateTime.now().toIso8601String(),
        'link': '/tenders/t1',
      });
      expect(n.type, NotificationType.tender);
      expect(n.link, '/tenders/t1');
      expect(AppNotification.fromJson(n.toJson()).link, '/tenders/t1');
    });
  });
}
