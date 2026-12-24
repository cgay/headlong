# Configuration file for the Sphinx documentation builder.
# https://www.sphinx-doc.org/en/master/usage/configuration.html

import os, sys
sys.path.insert(0, os.path.abspath('../../_packages/sphinx-extensions/current/src/sphinxcontrib'))
import dylan.domain

project = 'http'
copyright = '2026, Carl Gay'
author = 'Carl Gay'
version = '0.1.0'
release = '0.1.0'

extensions = ['dylan.domain']
primary_domain = 'dylan'
html_theme = 'furo'
