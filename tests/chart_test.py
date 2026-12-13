"""Render checks for deploy/helm/webterm (needs helm and PyYAML)."""
import subprocess
import unittest
from pathlib import Path

import yaml

CHART = Path(__file__).resolve().parent.parent / 'deploy' / 'helm' / 'webterm'


def render_all(*sets):
    """Every rendered document, in order."""
    args = ['helm', 'template', 'rel', str(CHART), '--namespace', 'ns']
    for item in sets:
        args += ['--set', item]
    out = subprocess.run(args, check=True, capture_output=True, text=True).stdout
    return [d for d in yaml.safe_load_all(out) if d]


def render(*sets):
    """The rendered documents by kind (the last one of a kind wins)."""
    return {d['kind']: d for d in render_all(*sets)}


class Chart(unittest.TestCase):
    def test_defaults_have_no_ingress(self):
        docs = render()
        self.assertEqual(set(docs), {'Deployment', 'Service'})
        pod = docs['Deployment']['spec']['template']['spec']
        self.assertIs(pod['automountServiceAccountToken'], False)
        self.assertEqual(docs['Deployment']['spec']['strategy']['type'], 'Recreate')
        term = pod['containers'][0]
        self.assertEqual(term['image'], 'webterm:latest')
        # sudo in the image is setuid: the chart must not block it.
        self.assertNotIn('securityContext', term)

    def test_digest_wins_over_tag(self):
        docs = render('image.digest=sha256:abc')
        image = docs['Deployment']['spec']['template']['spec']['containers'][0]['image']
        self.assertEqual(image, 'webterm@sha256:abc')

    def test_ingress_with_basic_auth(self):
        docs = render('ingress.enabled=true', 'ingress.hosts[0]=t.example.org',
                      'traefik.basicAuth.enabled=true',
                      'traefik.basicAuth.existingSecret=auth')
        self.assertEqual(docs['Middleware']['spec']['basicAuth']['secret'], 'auth')
        notes = docs['Ingress']['metadata']['annotations']
        self.assertEqual(notes['traefik.ingress.kubernetes.io/router.middlewares'],
                         'ns-rel-basic-auth@kubernetescrd')

    def test_compress_comes_after_basic_auth(self):
        docs = render_all('ingress.enabled=true', 'ingress.hosts[0]=t.example.org',
                          'traefik.basicAuth.enabled=true',
                          'traefik.basicAuth.existingSecret=auth',
                          'traefik.compress.enabled=true')
        specs = {d['metadata']['name']: d['spec'] for d in docs if d['kind'] == 'Middleware'}
        self.assertEqual(specs['rel-compress'], {'compress': {}})
        self.assertIn('rel-basic-auth', specs)
        ingress = [d for d in docs if d['kind'] == 'Ingress'][0]
        notes = ingress['metadata']['annotations']
        self.assertEqual(notes['traefik.ingress.kubernetes.io/router.middlewares'],
                         'ns-rel-basic-auth@kubernetescrd,ns-rel-compress@kubernetescrd')

    def test_no_middleware_annotation_by_default(self):
        docs = render('ingress.enabled=true', 'ingress.hosts[0]=t.example.org')
        self.assertNotIn('Middleware', docs)
        self.assertNotIn('annotations', docs['Ingress']['metadata'])

    def test_own_annotations_are_kept_next_to_the_middlewares(self):
        docs = render('ingress.enabled=true', 'ingress.hosts[0]=t.example.org',
                      'ingress.annotations.mine=yes', 'traefik.compress.enabled=true')
        notes = docs['Ingress']['metadata']['annotations']
        self.assertEqual(notes['mine'], 'yes')
        self.assertEqual(notes['traefik.ingress.kubernetes.io/router.middlewares'],
                         'ns-rel-compress@kubernetescrd')

    def test_basic_auth_needs_secret(self):
        with self.assertRaises(subprocess.CalledProcessError):
            render('ingress.enabled=true', 'traefik.basicAuth.enabled=true')

    def test_dotfiles_secret_mount(self):
        docs = render('dotfiles.url=ssh://git@h/d.git', 'dotfiles.existingSecret=df')
        pod = docs['Deployment']['spec']['template']['spec']
        env = {e['name']: e['value'] for e in pod['containers'][0]['env']}
        self.assertEqual(env['WEBTERM_GIT_KEY'], '/run/secrets/dotfiles/key')
        self.assertEqual(pod['volumes'][0]['secret']['secretName'], 'df')

    def test_persistent_home_creates_claim(self):
        docs = render('persistence.enabled=true')
        self.assertEqual(docs['PersistentVolumeClaim']['metadata']['name'], 'rel-home')
        pod = docs['Deployment']['spec']['template']['spec']
        self.assertEqual(pod['securityContext']['fsGroup'], 1000)
        mounts = pod['containers'][0]['volumeMounts']
        self.assertIn({'name': 'home', 'mountPath': '/home/term'}, mounts)

    def test_persistent_home_existing_claim(self):
        docs = render('persistence.enabled=true', 'persistence.existingClaim=mine')
        self.assertNotIn('PersistentVolumeClaim', docs)
        vols = docs['Deployment']['spec']['template']['spec']['volumes']
        self.assertEqual(vols[0]['persistentVolumeClaim']['claimName'], 'mine')


if __name__ == '__main__':
    unittest.main()
